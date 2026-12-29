package server_test

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/Rombond/tipsarr/backend/internal/follow"
	"github.com/Rombond/tipsarr/backend/internal/web"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/api"
	"github.com/Rombond/tipsarr/backend/internal/auth"
	"github.com/Rombond/tipsarr/backend/internal/avatars"
	"github.com/Rombond/tipsarr/backend/internal/boxoffice"
	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/i18n"
	"github.com/Rombond/tipsarr/backend/internal/issues"
	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/library"
	"github.com/Rombond/tipsarr/backend/internal/marks"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/playback"
	"github.com/Rombond/tipsarr/backend/internal/push"
	"github.com/Rombond/tipsarr/backend/internal/ratings"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/server"
	"github.com/Rombond/tipsarr/backend/internal/stats"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/store/storetest"
	"github.com/Rombond/tipsarr/backend/internal/suggestions"
	"github.com/Rombond/tipsarr/backend/internal/teasers"
	"github.com/Rombond/tipsarr/backend/internal/trailers"
)

// fakeJellyfin accepts alice/secret (admin) and bob/hunter2 (regular).
func fakeJellyfin(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/System/Info/Public", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"ServerName":"Test","Version":"10.10.0","Id":"abc"}`))
	})
	mux.HandleFunc("POST /Users/AuthenticateByName", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Username, Pw string }
		_ = json.NewDecoder(r.Body).Decode(&in)
		switch {
		case in.Username == "alice" && in.Pw == "secret":
			_, _ = w.Write([]byte(`{"AccessToken":"t","User":{"Id":"aaaaaaaabbbbccccddddeeeeeeeeeeee","Name":"alice","Policy":{"IsAdministrator":` + strconv.FormatBool(!jfAliceDemoted.Load()) + `}}}`))
		case in.Username == "bob" && in.Pw == "hunter2":
			_, _ = w.Write([]byte(`{"AccessToken":"t","User":{"Id":"bbbbbbbbbbbbccccddddeeeeeeeeeeee","Name":"bob","Policy":{"IsAdministrator":false}}}`))
		default:
			w.WriteHeader(http.StatusUnauthorized)
		}
	})
	// Quick Connect: "good" is an approved secret (bob's)
	mux.HandleFunc("POST /QuickConnect/Initiate", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"Code":"123456","Secret":"good","Authenticated":false}`))
	})
	mux.HandleFunc("GET /QuickConnect/Connect", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("secret") != "good" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		_, _ = w.Write([]byte(`{"Code":"123456","Secret":"good","Authenticated":true}`))
	})
	mux.HandleFunc("POST /Users/AuthenticateWithQuickConnect", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Secret string }
		_ = json.NewDecoder(r.Body).Decode(&in)
		if in.Secret != "good" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_, _ = w.Write([]byte(`{"AccessToken":"t","User":{"Id":"bbbbbbbbbbbbccccddddeeeeeeeeeeee","Name":"bob","Policy":{"IsAdministrator":false}}}`))
	})
	// ---- library / history (need the API key) ----
	const aliceID, bobID = "aaaaaaaabbbbccccddddeeeeeeeeeeee", "bbbbbbbbbbbbccccddddeeeeeeeeeeee"
	keyed := func(h http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			if !strings.Contains(r.Header.Get("Authorization"), `Token="jfkey"`) || r.Header.Get("X-Emby-Token") != "" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			h(w, r)
		}
	}
	writeItems := func(w http.ResponseWriter, items string) {
		_, _ = w.Write([]byte(`{"Items":[` + items + `],"TotalRecordCount":0}`))
	}
	mux.HandleFunc("/Users", keyed(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`[{"Id":"` + aliceID + `","Name":"alice","Policy":{"IsAdministrator":true}},{"Id":"` + bobID + `","Name":"bob","Policy":{"IsAdministrator":false}},{"Id":"cccccccccccccccccccccccccccccccc","Name":"carol","Policy":{"IsAdministrator":false}}]`))
	}))
	mux.HandleFunc("GET /Plugins", keyed(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`[{"Id":"p1","Name":"Webhook","Status":"Active"},{"Id":"958aad66378d4a2db89ba76f0ee1b06a","Name":"LDAP Authentication","Status":"Active"}`))
		if jfPlayback.Load() {
			_, _ = w.Write([]byte(`,{"Id":"5c53438191a343cb907a35aa02eb9d2c","Name":"Playback Reporting","Status":"Active"}`))
		}
		_, _ = w.Write([]byte(`]`))
	}))
	mux.HandleFunc("GET /Plugins/{id}/Configuration", keyed(func(w http.ResponseWriter, r *http.Request) {
		if r.PathValue("id") != "958aad66378d4a2db89ba76f0ee1b06a" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		_, _ = w.Write([]byte(`{"LdapServer":"127.0.0.1","LdapPort":1,"UseSsl":false,"LdapBindUser":"uid=svc,ou=people,dc=x,dc=com","LdapBindPassword":"pw","LdapBaseDn":"ou=people,dc=x,dc=com"}`))
	}))
	// one user: used to re-check a session's account (jfDisabled lists ids answering "disabled")
	mux.HandleFunc("GET /Users/{id}", keyed(func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		names := map[string]string{aliceID: "alice", bobID: "bob", "cccccccccccccccccccccccccccccccc": "carol"}
		name, ok := names[id]
		if !ok {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		_, _ = w.Write([]byte(`{"Id":"` + id + `","Name":"` + name + `","Policy":{"IsAdministrator":` + strconv.FormatBool(id == aliceID && !jfAliceDemoted.Load()) + `,"IsDisabled":` + strconv.FormatBool(jfDisabled.Load() == id) + `}}`))
	}))
	// Playback Reporting plugin: a few plays, newest rowid 4; only fixed queries are expected
	mux.HandleFunc("POST /user_usage_stats/submit_custom_query", keyed(func(w http.ResponseWriter, r *http.Request) {
		var in struct{ CustomQueryString string }
		_ = json.NewDecoder(r.Body).Decode(&in)
		q := in.CustomQueryString
		if !strings.HasPrefix(q, "SELECT ") {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		day := func(h int) string {
			return time.Now().Add(-time.Duration(h) * time.Hour).Format("2006-01-02 15:04:05.0000000")
		}
		all := [][]string{
			{"1", day(72), aliceID, "aaaa0000000000000000000000000001", "Movie", "Movie One", "7200"},
			{"2", day(48), aliceID, "e1", "Episode", "Show Two - s01e01 - Pilot", "2700"},
			{"3", day(47), aliceID, "e2", "Episode", "Show Two - s01e02 - Next", "30"},
			{"4", day(24), bobID, "aaaa0000000000000000000000000001", "Movie", "Movie One", "3600"},
		}
		if jfRemovedPlay.Load() { // a movie that was played and then deleted from Jellyfin
			all = append(all, []string{"5", day(10), aliceID, "00000000000000000000000000dead1", "Movie", "Gone Movie", "5400"})
		}
		out := map[string]any{"colums": []string{"x"}, "results": [][]string{}, "message": ""}
		switch {
		case strings.Contains(q, "MAX(rowid)"):
			out["results"] = [][]string{{strconv.Itoa(len(all))}}
		case strings.Contains(q, "rowid > 0 "):
			out["results"] = all
		}
		_ = json.NewEncoder(w).Encode(out)
	}))
	mux.HandleFunc("GET /Items/{id}/Images/Primary", keyed(func(w http.ResponseWriter, r *http.Request) {
		if r.PathValue("id") != "aaaa0000000000000000000000000001" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write([]byte("JFPOSTER"))
	}))
	mux.HandleFunc("/Items", keyed(func(w http.ResponseWriter, r *http.Request) {
		if ids := r.URL.Query().Get("Ids"); ids != "" { // episodes -> their show
			var items []string
			for _, id := range strings.Split(ids, ",") {
				items = append(items, `{"Id":"`+id+`","Type":"Episode","SeriesId":"js1"}`)
			}
			writeItems(w, strings.Join(items, ","))
			return
		}
		switch r.URL.Query().Get("IncludeItemTypes") {
		case "Movie,Series":
			if jfBoxed.Load() && r.URL.Query().Get("CollapseBoxSetItems") == "false" {
				writeItems(w, `{"Id":"bbbb0000000000000000000000000005","Name":"Boxed Movie","Type":"Movie","ProviderIds":{"Tmdb":"5"},"Genres":["Family"],"ProductionYear":2009,"RunTimeTicks":57600000000,"CommunityRating":8.3,"DateCreated":"2026-09-20T10:00:00Z"},
					{"Id":"aaaa0000000000000000000000000001","Name":"Movie One","Type":"Movie","ProviderIds":{"Tmdb":"1"},"Genres":["Action","Drama"],"ProductionYear":2024,"RunTimeTicks":72000000000,"CommunityRating":7.5,"DateCreated":"2026-09-01T10:00:00Z","ImageTags":{"Primary":"tg1"}},
					{"Id":"js1","Name":"Show Two","Type":"Series","ProviderIds":{"Tmdb":"2"},"Genres":["Drama"],"ProductionYear":2023,"RunTimeTicks":27000000000,"CommunityRating":8.1,"DateCreated":"2026-09-10T10:00:00Z"}`)
				return
			}
			writeItems(w, `{"Id":"aaaa0000000000000000000000000001","Name":"Movie One","Type":"Movie","ProviderIds":{"Tmdb":"1"},"Genres":["Action","Drama"],"ProductionYear":2024,"RunTimeTicks":72000000000,"CommunityRating":7.5,"DateCreated":"2026-09-01T10:00:00Z","ImageTags":{"Primary":"tg1"}},
				{"Id":"jm9","Name":"No Tmdb","Type":"Movie","ProviderIds":{}},
				{"Id":"js1","Name":"Show Two","Type":"Series","ProviderIds":{"Tmdb":"2"},"Genres":["Drama"],"ProductionYear":2023,"RunTimeTicks":27000000000,"CommunityRating":8.1,"DateCreated":"2026-09-10T10:00:00Z"}`)
		case "Episode":
			var eps []string
			for i := 1; i <= 10; i++ { // season 1 complete, season 2 absent
				eps = append(eps, `{"Id":"e`+strconv.Itoa(i)+`","Type":"Episode","SeriesId":"js1","ParentIndexNumber":1,"IndexNumber":`+strconv.Itoa(i)+`}`)
			}
			writeItems(w, strings.Join(eps, ","))
		default:
			w.WriteHeader(http.StatusBadRequest)
		}
	}))
	mux.HandleFunc("/Users/"+aliceID+"/Items", keyed(func(w http.ResponseWriter, r *http.Request) {
		writeItems(w, `{"Id":"aaaa0000000000000000000000000001","Type":"Movie","ProviderIds":{"Tmdb":"1"},"UserData":{"Played":true,"PlayCount":2,"LastPlayedDate":"2026-09-01T10:00:00Z"}},
			{"Id":"e1","Type":"Episode","SeriesId":"js1","UserData":{"Played":true,"PlayCount":1,"LastPlayedDate":"2026-09-02T10:00:00Z"}},
			{"Id":"e2","Type":"Episode","SeriesId":"js1","UserData":{"Played":true,"PlayCount":1,"LastPlayedDate":"2026-09-03T10:00:00Z"}},
			{"Id":"eX","Type":"Episode","SeriesId":"unknown-series","UserData":{"Played":true,"PlayCount":1,"LastPlayedDate":"2026-09-03T10:00:00Z"}}`)
	}))
	mux.HandleFunc("/Users/cccccccccccccccccccccccccccccccc/Items", keyed(func(w http.ResponseWriter, r *http.Request) { writeItems(w, "") }))
	mux.HandleFunc("/Users/"+bobID+"/Items", keyed(func(w http.ResponseWriter, r *http.Request) { writeItems(w, "") }))
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv
}

var tmdbHits atomic.Int32

// jfPlayback makes the fake Jellyfin list the Playback Reporting plugin.
var jfPlayback atomic.Bool

// jfRemovedPlay adds a play of a movie that is not in the library (and is known to the fake TMDB).
var jfRemovedPlay atomic.Bool

// jfBoxed adds a movie that sits in a Jellyfin collection: like the real server, the fake hides it
// unless the request says CollapseBoxSetItems=false.
var jfBoxed atomic.Bool

// jfDisabled is the id of the one fake Jellyfin user currently reported as disabled.
var jfDisabled atomic.Value

// jfAliceDemoted: Jellyfin no longer makes alice an administrator.
var jfAliceDemoted atomic.Bool

func init() { jfDisabled.Store("") }

// fakeTMDB serves just enough of the TMDB API for the handlers under test.
func fakeTMDB(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	hit := func(h http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			tmdbHits.Add(1)
			if r.URL.Query().Get("api_key") != "k123" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			h(w, r)
		}
	}
	mux.HandleFunc("/trending/all/week", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"page":1,"total_pages":3,"results":[
			{"id":1,"media_type":"movie","title":"Movie One","release_date":"2024-01-02","poster_path":"/p1.jpg","vote_average":7.5},
			{"id":2,"media_type":"tv","name":"Show Two","first_air_date":"2023-05-06","poster_path":"/p2.jpg"},
			{"id":3,"media_type":"person","name":"Someone"}]}`))
	}))
	mux.HandleFunc("/movie/1", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":1,"title":"Movie One","runtime":120,"genres":[{"id":28,"name":"Action"}],
			"imdb_id":"tt1","budget":63000000,"revenue":463517383,"production_companies":[{"name":"Warner Bros."},{"name":"Village Roadshow"}],"belongs_to_collection":{"id":9,"name":"Saga","backdrop_path":"/sagab.jpg"},
			"videos":{"results":[{"key":"abc123","site":"YouTube","type":"Trailer","official":false},{"key":"OFFICIAL001","site":"YouTube","type":"Trailer","official":true},{"key":"vim","site":"Vimeo","type":"Trailer","official":true}]},
			"credits":{"cast":[{"id":5,"name":"Ann","character":"Hero"}],"crew":[{"id":6,"name":"Dir","job":"Director"},{"id":7,"name":"X","job":"Editor"}]},
			"recommendations":{"results":[{"id":4,"title":"Rec"}]},"similar":{"results":[]}}`))
	}))
	mux.HandleFunc("/tv/2", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":2,"name":"Show Two","episode_run_time":[45],"number_of_seasons":2,"number_of_episodes":20,
			"seasons":[{"season_number":1,"name":"Season 1","episode_count":10},{"season_number":2,"name":"Season 2","episode_count":10}],
			"external_ids":{"imdb_id":"tt2","tvdb_id":81189},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	mux.HandleFunc("/tv/2/season/1", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"season_number":1,"name":"Season 1","episodes":[
			{"episode_number":1,"name":"One"},{"episode_number":2,"name":"Two"},{"episode_number":3,"name":"Three"}]}`))
	}))
	mux.HandleFunc("/search/multi", hit(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("include_adult") == "true" {
			_, _ = w.Write([]byte(`{"page":1,"total_pages":1,"results":[
				{"id":290953,"media_type":"tv","name":"The Black Dagger Brotherhood","adult":true}]}`))
			return
		}
		_, _ = w.Write([]byte(`{"page":1,"total_pages":1,"results":[
			{"id":1,"media_type":"movie","title":"Movie One"},{"id":8,"media_type":"person","name":"Zed","profile_path":"/z.jpg"}]}`))
	}))
	mux.HandleFunc("/movie/5", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":5,"title":"Request Me","release_date":"2025-05-05","poster_path":"/rm.jpg","genres":[],
			"credits":{"cast":[],"crew":[]},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	rec := func(kind string, ids ...int) string {
		var parts []string
		for _, id := range ids {
			title := "title"
			if kind == "tv" {
				title = "name"
			}
			parts = append(parts, `{"id":`+strconv.Itoa(id)+`,"`+title+`":"R`+strconv.Itoa(id)+`","poster_path":"/r`+strconv.Itoa(id)+`.jpg","vote_average":7}`)
		}
		return `{"page":1,"total_pages":1,"results":[` + strings.Join(parts, ",") + `]}`
	}
	mux.HandleFunc("/movie/1/recommendations", hit(func(w http.ResponseWriter, r *http.Request) { _, _ = w.Write([]byte(rec("movie", 10, 11, 12, 13, 1))) }))
	mux.HandleFunc("/movie/1/similar", hit(func(w http.ResponseWriter, r *http.Request) { _, _ = w.Write([]byte(rec("movie", 11, 15, 16))) }))
	mux.HandleFunc("/tv/2/recommendations", hit(func(w http.ResponseWriter, r *http.Request) { _, _ = w.Write([]byte(rec("tv", 20, 21, 22, 23, 24))) }))
	mux.HandleFunc("/tv/2/similar", hit(func(w http.ResponseWriter, r *http.Request) { _, _ = w.Write([]byte(rec("tv", 25))) }))
	mux.HandleFunc("/search/movie", hit(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("query") {
		case "Verity":
			_, _ = w.Write([]byte(`{"results":[{"id":900,"title":"Verity","release_date":"2026-10-02","poster_path":"/v.jpg","vote_average":7.1,"overview":"A thriller."}]}`))
		case "Resident Evil":
			_, _ = w.Write([]byte(`{"results":[{"id":901,"title":"Resident Evil","release_date":"2002-03-15","poster_path":"/re1.jpg"},{"id":902,"title":"Resident Evil","release_date":"2026-08-28","poster_path":"/re2.jpg"}]}`))
		case "Gone Movie":
			_, _ = w.Write([]byte(`{"results":[{"id":77,"title":"Gone Movie","release_date":"2019-05-05","poster_path":"/gone.jpg","vote_average":7.1}]}`))
		case "Heart of the Beast":
			_, _ = w.Write([]byte(`{"results":[{"id":903,"title":"Heart of the Beast: Part One","release_date":"2026-09-18","poster_path":"/hb.jpg"}]}`))
		default:
			_, _ = w.Write([]byte(`{"results":[]}`))
		}
	}))
	mux.HandleFunc("/tv/30", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":30,"name":"Anime Show","original_language":"ja","genres":[{"id":16,"name":"Animation"}],
			"number_of_seasons":1,"number_of_episodes":12,"seasons":[{"season_number":1,"name":"Season 1","episode_count":12}],
			"external_ids":{"tvdb_id":555},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	for _, id := range []string{"10", "11", "12", "13", "15", "16"} {
		id := id
		mux.HandleFunc("/movie/"+id, hit(func(w http.ResponseWriter, r *http.Request) {
			videos := `{"results":[]}`
			if id == "10" || id == "11" { // two recommended titles with a trailer, to try the Teasers order
				videos = `{"results":[{"key":"RECTRAILER` + id[1:] + `","site":"YouTube","type":"Trailer","official":true}]}`
			}
			_, _ = w.Write([]byte(`{"id":` + id + `,"title":"R` + id + `","poster_path":"/r` + id + `.jpg","genres":[],"videos":` + videos + `,"credits":{"cast":[],"crew":[]},"recommendations":{"results":[]},"similar":{"results":[]}}`))
		}))
	}
	// the one title the Teasers pool can hold: upcoming, not in the library, with a trailer
	mux.HandleFunc("/movie/upcoming", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"page":1,"total_pages":1,"results":[{"id":7,"title":"Coming Soon","release_date":"2099-01-01","poster_path":"/cs.jpg","vote_average":6.5}]}`))
	}))
	mux.HandleFunc("/movie/7", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":7,"title":"Coming Soon","release_date":"2099-01-01","poster_path":"/cs.jpg","genres":[],"videos":{"results":[{"key":"UPCOMING007","site":"YouTube","type":"Trailer","official":true}]},"credits":{"cast":[],"crew":[]},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	mux.HandleFunc("/movie/904", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":904,"title":"Digger (2026)","release_date":"2026-10-02","poster_path":"/dg.jpg","vote_average":6.4,"overview":"Pinned by hand.",
			"genres":[],"credits":{"cast":[],"crew":[]},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	mux.HandleFunc("/movie/77", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":77,"title":"Gone Movie","release_date":"2019-05-05","poster_path":"/gone.jpg","vote_average":7.1,"genres":[{"id":53,"name":"Thriller"}],"credits":{"cast":[],"crew":[]},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	// Bleach: TMDB has two regular seasons where Sonarr (TVDB) has 17 (see bleach_fixture_test.go)
	mux.HandleFunc("/tv/30984", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":30984,"name":"Bleach","first_air_date":"2004-10-05","original_language":"ja","genres":[{"id":16,"name":"Animation"}],"number_of_seasons":2,"number_of_episodes":416,
			"seasons":[{"season_number":0,"name":"Specials","episode_count":4},{"season_number":1,"name":"Bleach","episode_count":366,"air_date":"2004-10-05","poster_path":"/b1.jpg"},
			{"season_number":2,"name":"Thousand-Year Blood War","episode_count":50,"air_date":"2022-10-11","poster_path":"/tybw.jpg"}],
			"external_ids":{"tvdb_id":74796},"recommendations":{"results":[]},"similar":{"results":[]}}`))
	}))
	mux.HandleFunc("/tv/30984/season/2", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"season_number":2,"name":"Thousand-Year Blood War","air_date":"2022-10-11","episodes":[
			{"episode_number":1,"name":"The Blood Warfare"},{"episode_number":2,"name":"Foundation Stones"},{"episode_number":3,"name":"March of the Starcross"}]}`))
	}))
	// a saga: one released part (1), one released part (5), one announced (7), one without a date
	mux.HandleFunc("/collection/9", hit(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"id":9,"name":"Saga","overview":"All of it.","backdrop_path":"/sagab.jpg","parts":[
			{"id":7,"title":"Coming Soon","release_date":"2099-01-01","poster_path":"/cs.jpg"},
			{"id":5,"title":"Request Me","release_date":"2025-05-05","poster_path":"/rm.jpg"},
			{"id":1,"title":"Movie One","release_date":"2024-01-02","poster_path":"/p1.jpg"},
			{"id":8,"title":"Rumoured","release_date":""}]}`))
	}))
	mux.HandleFunc("/movie/404", hit(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusNotFound) }))
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv
}

func fakeImages(t *testing.T) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/w185/AbCdEf123456.jpg" {
			w.Header().Set("Content-Type", "image/jpeg")
			_, _ = w.Write([]byte("JPEGDATA"))
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(srv.Close)
	return srv
}

var bomHits struct {
	sync.Mutex
	urls []string
}

// fakeBOM serves the real chart fixture for two weekends and an empty page for the rest.
func fakeBOM(t *testing.T) *httptest.Server {
	t.Helper()
	fixture, err := os.ReadFile("../boxoffice/testdata/weekend.html")
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		bomHits.Lock()
		bomHits.urls = append(bomHits.urls, r.URL.RequestURI())
		bomHits.Unlock()
		served := false
		for _, wk := range []string{"W40", "W39", "W38", "W37", "W36", "W35", "W34", "W33", "W32"} {
			served = served || strings.HasPrefix(r.URL.Path, "/weekend/2026"+wk+"/")
		}
		if served {
			_, _ = w.Write(fixture)
			return
		}
		_, _ = w.Write([]byte("<html><body>no data yet</body></html>"))
	}))
	t.Cleanup(srv.Close)
	return srv
}

type env struct {
	app      *httptest.Server
	st       *store.Store
	lib      *library.Service
	reqs     *requests.Service
	sugg     *suggestions.Service
	files    *trailers.Service
	teasers  *teasers.Service
	box      *boxoffice.Service
	hub      *events.Hub
	notifier *notify.Service
	ratings  *ratings.Service
}

func newApp(t *testing.T) *httptest.Server {
	app, _, _ := newAppFull(t)
	return app
}

func newAppFull(t *testing.T) (*httptest.Server, *store.Store, *library.Service) {
	e := newEnv(t, true)
	return e.app, e.st, e.lib
}

func newEnv(t *testing.T, dryRun bool) *env {
	return newEnvWith(t, dryRun, "")
}

func newEnvWith(t *testing.T, dryRun bool, setupToken string) *env {
	t.Helper()
	return newEnvOpts(t, dryRun, setupToken, false, false)
}

func newEnvOpts(t *testing.T, dryRun bool, setupToken string, demoMode, secureCookies bool) *env {
	t.Helper()
	tm, im := fakeTMDB(t), fakeImages(t)
	st := storetest.Open(t)
	lib := library.New(st)
	lib.SetDebounce(20 * time.Millisecond)
	jm := jobs.New(st)
	jm.Register(jobs.Job{Name: "library-sync", Every: time.Hour, InitialDelay: time.Hour, Run: func(ctx context.Context) (i18n.Msg, error) {
		r, err := lib.SyncLibrary(ctx)
		return r.Msg(), err
	}})
	jm.Register(jobs.Job{Name: "history-sync", Every: time.Hour, InitialDelay: time.Hour, Run: func(ctx context.Context) (i18n.Msg, error) {
		r, err := lib.SyncHistory(ctx, "")
		return r.Msg(), err
	}})
	hub := events.New()
	mediaSvc := media.New(st, tm.URL)
	notifier := notify.New(st, dryRun)
	notifier.SetRetryDelays(10*time.Millisecond, 10*time.Millisecond)
	pusher := push.New(st, dryRun)
	pusher.SetRetryDelays(10*time.Millisecond, 10*time.Millisecond)
	notifier.SetPusher(pusher)
	reqs := requests.New(st, mediaSvc, hub, notifier, dryRun)
	var followSvc *follow.Service
	if !demoMode {
		followSvc = follow.New(st, pusher)
		reqs.SetLive(followSvc)
		followSvc.Start(t.Context())
	}
	mediaSvc.SetSeasonSource(reqs.SeasonSource())
	box := boxoffice.New(st, mediaSvc, fakeBOM(t).URL)
	box.SetPause(0)
	box.SetNow(func() time.Time { return time.Date(2026, 10, 6, 12, 0, 0, 0, time.UTC) }) // a Tuesday: latest weekend is 2026W40
	jm.Register(jobs.Job{Name: "boxoffice-refresh", Every: time.Hour, InitialDelay: time.Hour, Run: box.Refresh})
	sugg := suggestions.New(st, mediaSvc, hub)
	trailerFiles := trailers.New(st, filepath.Join(t.TempDir(), "trailers"))
	teaserSvc := teasers.New(st, mediaSvc, sugg, trailerFiles)
	sugg.SetQueueDelay(20 * time.Millisecond)
	lib.OnHistoryChanged = sugg.QueueRefresh
	ratingsSvc := ratings.New(st)
	authSvc := auth.New(st)
	pb := playback.New(st, mediaSvc)
	jm.Register(jobs.Job{Name: "playback-sync", Every: time.Hour, InitialDelay: time.Hour, Run: func(ctx context.Context) (i18n.Msg, error) {
		msg, err := pb.Sync(ctx)
		if errors.Is(err, playback.ErrNotInstalled) {
			return i18n.M("srv.job.skip.playback_missing"), jobs.ErrSkipped
		}
		return msg, err
	}})
	issueSvc := issues.New(st, mediaSvc, hub, notifier)
	issueSvc.SetArr(reqs)
	authSvc.SetRecheckEvery(0) // tests: ask the fake Jellyfin about the account on every request
	h, _ := server.New(api.Deps{
		Store: st, Stats: stats.New(st), Ratings: ratingsSvc, Auth: authSvc, Media: mediaSvc, Library: lib, Jobs: jm, Requests: reqs, Issues: issueSvc, Avatars: avatars.New(t.TempDir(), st), Suggestions: sugg, Teasers: teaserSvc, Trailers: trailerFiles, BoxOffice: box, Marks: marks.New(st, mediaSvc), LoginLimiter: testLimiter(st), SetupToken: setupToken, SecureCookies: secureCookies, Hub: hub, Notify: notifier, Push: pusher, Follow: followSvc,
		DryRun: dryRun, Demo: demoMode, ConfigDir: t.TempDir(), ImageBaseURL: im.URL,
	})
	app := httptest.NewServer(h)
	t.Cleanup(app.Close)
	return &env{app: app, st: st, lib: lib, reqs: reqs, sugg: sugg, files: trailerFiles, teasers: teaserSvc, box: box, hub: hub, notifier: notifier, ratings: ratingsSvc}
}

func call(t *testing.T, app *httptest.Server, method, path, body string, cookies ...*http.Cookie) (*http.Response, string) {
	t.Helper()
	req, _ := http.NewRequest(method, app.URL+path, strings.NewReader(body))
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	for _, c := range cookies {
		req.AddCookie(c)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var sb strings.Builder
	buf := make([]byte, 4096)
	for {
		n, err := resp.Body.Read(buf)
		sb.Write(buf[:n])
		if err != nil {
			break
		}
	}
	return resp, sb.String()
}

func sessionCookie(resp *http.Response) *http.Cookie {
	for _, c := range resp.Cookies() {
		if c.Name == auth.CookieName {
			return c
		}
	}
	return nil
}

func TestSetupLoginFlow(t *testing.T) {
	t.Parallel()
	jf := fakeJellyfin(t)
	app := newApp(t)

	// not configured: login is unavailable, status says so
	if _, body := call(t, app, "GET", "/api/v1/setup/status", ""); !strings.Contains(body, `"configured":false`) {
		t.Fatalf("status = %s", body)
	}
	if resp, _ := call(t, app, "POST", "/api/v1/auth/login", `{"username":"alice","password":"secret"}`); resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("login before setup = %d", resp.StatusCode)
	}

	// bad Jellyfin URL is rejected, good one accepted, second setup refused
	if resp, _ := call(t, app, "POST", "/api/v1/setup", `{"jellyfinUrl":"http://127.0.0.1:1"}`); resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("bad url setup = %d", resp.StatusCode)
	}
	if resp, body := call(t, app, "POST", "/api/v1/setup", `{"jellyfinUrl":"`+jf.URL+`"}`); resp.StatusCode != 200 {
		t.Fatalf("setup = %d %s", resp.StatusCode, body)
	}
	if resp, _ := call(t, app, "POST", "/api/v1/setup", `{"jellyfinUrl":"`+jf.URL+`"}`); resp.StatusCode != http.StatusConflict {
		t.Fatalf("second setup = %d", resp.StatusCode)
	}

	// wrong password
	if resp, _ := call(t, app, "POST", "/api/v1/auth/login", `{"username":"alice","password":"nope"}`); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad login = %d", resp.StatusCode)
	}

	// /me needs a session
	if resp, _ := call(t, app, "GET", "/api/v1/me", ""); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anonymous /me = %d", resp.StatusCode)
	}

	// admin login
	resp, body := call(t, app, "POST", "/api/v1/auth/login", `{"username":"alice","password":"secret"}`)
	c := sessionCookie(resp)
	if resp.StatusCode != 200 || c == nil || !c.HttpOnly {
		t.Fatalf("login = %d cookie=%v body=%s", resp.StatusCode, c, body)
	}
	if !strings.Contains(body, `"role":"admin"`) {
		t.Fatalf("expected admin role: %s", body)
	}
	if _, body := call(t, app, "GET", "/api/v1/me", "", c); !strings.Contains(body, `"name":"alice"`) {
		t.Fatalf("/me = %s", body)
	}

	// regular user stays a user
	resp, body = call(t, app, "POST", "/api/v1/auth/login", `{"username":"bob","password":"hunter2"}`)
	if !strings.Contains(body, `"role":"user"`) {
		t.Fatalf("bob = %s", body)
	}
	_ = resp

	// logout kills the session
	call(t, app, "POST", "/api/v1/auth/logout", "", c)
	if resp, _ := call(t, app, "GET", "/api/v1/me", "", c); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("/me after logout = %d", resp.StatusCode)
	}
}

func TestHealthAndOpenAPI(t *testing.T) {
	t.Parallel()
	app := newApp(t)
	if resp, body := call(t, app, "GET", "/api/v1/health", ""); resp.StatusCode != 200 || !strings.Contains(body, `"ok":true`) {
		t.Fatalf("health = %d %s", resp.StatusCode, body)
	}
	if resp, body := call(t, app, "GET", "/api/v1/openapi.json", ""); resp.StatusCode != 200 || !strings.Contains(body, `"/auth/login"`) {
		t.Fatalf("openapi = %d %.200s", resp.StatusCode, body)
	}
	// unknown non-API path falls through to the SPA handler: index.html when a frontend is
	// embedded (make test builds one), a 404 hint otherwise (CI backend job)
	want := http.StatusNotFound
	if web.Built() {
		want = http.StatusOK
	}
	if resp, _ := call(t, app, "GET", "/some/page", ""); resp.StatusCode != want {
		t.Fatalf("spa fallback = %d, want %d", resp.StatusCode, want)
	}
}

// loginAs sets Jellyfin up (if needed) and returns a session cookie for the user.
func loginAs(t *testing.T, app *httptest.Server, jfURL, user, pass string) *http.Cookie {
	t.Helper()
	call(t, app, "POST", "/api/v1/setup", `{"jellyfinUrl":"`+jfURL+`"}`) // 409 on repeat is fine
	resp, body := call(t, app, "POST", "/api/v1/auth/login", `{"username":"`+user+`","password":"`+pass+`"}`)
	c := sessionCookie(resp)
	if c == nil {
		t.Fatalf("login %s failed: %d %s", user, resp.StatusCode, body)
	}
	return c
}

func TestMediaEndpoints(t *testing.T) {
	jf := fakeJellyfin(t)
	app := newApp(t)
	admin := loginAs(t, app, jf.URL, "alice", "secret")
	bob := loginAs(t, app, jf.URL, "bob", "hunter2")

	// anonymous is refused
	if resp, _ := call(t, app, "GET", "/api/v1/discover/trending", ""); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anon trending = %d", resp.StatusCode)
	}
	// TMDB key not configured yet
	if resp, _ := call(t, app, "GET", "/api/v1/discover/trending", "", bob); resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("no key trending = %d", resp.StatusCode)
	}

	// settings: admin only, key is write-only
	if resp, _ := call(t, app, "PUT", "/api/v1/admin/settings", `{"tmdbApiKey":"k123"}`, bob); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("user settings = %d", resp.StatusCode)
	}
	resp, body := call(t, app, "PUT", "/api/v1/admin/settings", `{"tmdbApiKey":"k123"}`, admin)
	if resp.StatusCode != 200 || !strings.Contains(body, `"tmdbConfigured":true`) || strings.Contains(body, "k123") || !strings.Contains(body, `"dryRun":true`) {
		t.Fatalf("settings = %d %s", resp.StatusCode, body)
	}

	// trending: people filtered out, items normalised
	_, body = call(t, app, "GET", "/api/v1/discover/trending", "", bob)
	var trending struct {
		TotalPages int          `json:"totalPages"`
		Items      []media.Item `json:"items"`
	}
	if err := json.Unmarshal([]byte(body), &trending); err != nil || len(trending.Items) != 2 || trending.TotalPages != 3 {
		t.Fatalf("trending = %s (%v)", body, err)
	}
	if it := trending.Items[1]; it.Type != "tv" || it.Title != "Show Two" || it.ReleaseDate != "2023-05-06" || it.Availability != "none" {
		t.Fatalf("tv item = %+v", it)
	}

	// second identical call is served from the DB cache
	before := tmdbHits.Load()
	call(t, app, "GET", "/api/v1/discover/trending", "", bob)
	if tmdbHits.Load() != before {
		t.Fatal("expected cache hit, TMDB was called again")
	}

	// movie detail
	_, body = call(t, app, "GET", "/api/v1/media/movie/1", "", bob)
	var d media.Detail
	if err := json.Unmarshal([]byte(body), &d); err != nil {
		t.Fatal(err)
	}
	if d.Title != "Movie One" || d.RuntimeMinutes != 120 || d.IMDbID != "tt1" || d.CollectionID != 9 ||
		len(d.Cast) != 1 || len(d.Directors) != 1 || d.Directors[0].Name != "Dir" || len(d.Recommendations) != 1 || d.Recommendations[0].Type != "movie" {
		t.Fatalf("detail = %+v", d)
	}
	// tv detail: seasons, runtime from episode_run_time
	_, body = call(t, app, "GET", "/api/v1/media/tv/2", "", bob)
	var tv media.Detail
	_ = json.Unmarshal([]byte(body), &tv)
	if tv.Type != "tv" || tv.Title != "Show Two" || tv.RuntimeMinutes != 45 || len(tv.Seasons) != 2 || tv.NumberOfEpisodes != 20 {
		t.Fatalf("tv detail = %s", body)
	}
	// unknown id -> 404, bad type -> 422
	if resp, _ := call(t, app, "GET", "/api/v1/media/movie/404", "", bob); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("404 = %d", resp.StatusCode)
	}
	if resp, _ := call(t, app, "GET", "/api/v1/media/book/1", "", bob); resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("bad type = %d", resp.StatusCode)
	}

	// search splits items and people
	_, body = call(t, app, "GET", "/api/v1/search?q=movie", "", bob)
	var sr media.SearchResult
	_ = json.Unmarshal([]byte(body), &sr)
	if len(sr.Items) != 1 || len(sr.People) != 1 || sr.People[0].Name != "Zed" {
		t.Fatalf("search = %s", body)
	}
	if resp, _ := call(t, app, "GET", "/api/v1/search", "", bob); resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("search without q = %d", resp.StatusCode)
	}
}

func TestImageProxy(t *testing.T) {
	t.Parallel()
	jf := fakeJellyfin(t)
	app := newApp(t)
	bob := loginAs(t, app, jf.URL, "bob", "hunter2")

	if resp, _ := call(t, app, "GET", "/api/v1/images/tmdb/w185/AbCdEf123456.jpg", ""); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anon image = %d", resp.StatusCode)
	}
	resp, body := call(t, app, "GET", "/api/v1/images/tmdb/w185/AbCdEf123456.jpg", "", bob)
	if resp.StatusCode != 200 || body != "JPEGDATA" || !strings.Contains(resp.Header.Get("Cache-Control"), "immutable") {
		t.Fatalf("image = %d %q %v", resp.StatusCode, body, resp.Header)
	}
	// again: served from the disk cache (upstream could now be down; here just must still work)
	if resp, body = call(t, app, "GET", "/api/v1/images/tmdb/w185/AbCdEf123456.jpg", "", bob); resp.StatusCode != 200 || body != "JPEGDATA" {
		t.Fatalf("cached image = %d %q", resp.StatusCode, body)
	}
	for _, bad := range []string{"/api/v1/images/tmdb/w999/AbCdEf123456.jpg", "/api/v1/images/tmdb/w185/..%2f..%2fx.jpg", "/api/v1/images/tmdb/w185/nope.jpg"} {
		if resp, _ := call(t, app, "GET", bad, "", bob); resp.StatusCode != http.StatusNotFound {
			t.Fatalf("%s = %d", bad, resp.StatusCode)
		}
	}
}

// waitFor polls cond for up to 3s.
func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	for i := 0; i < 150; i++ {
		if cond() {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func TestLibrarySyncAndAvailability(t *testing.T) {
	t.Parallel()
	jf := fakeJellyfin(t)
	app, st, _ := newAppFull(t)
	admin := loginAs(t, app, jf.URL, "alice", "secret")
	bob := loginAs(t, app, jf.URL, "bob", "hunter2")
	call(t, app, "PUT", "/api/v1/admin/settings", `{"tmdbApiKey":"k123"}`, admin)

	// before any sync nothing is available
	_, body := call(t, app, "GET", "/api/v1/discover/trending", "", bob)
	if strings.Contains(body, `"availability":"available"`) {
		t.Fatalf("unexpected availability before sync: %s", body)
	}

	// sync needs the API key and an admin
	if resp, _ := call(t, app, "POST", "/api/v1/admin/sync/library-sync", "", admin); resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("sync without key = %d", resp.StatusCode)
	}
	if resp, _ := call(t, app, "POST", "/api/v1/admin/sync/library-sync", "", bob); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("user sync = %d", resp.StatusCode)
	}
	resp, body := call(t, app, "PUT", "/api/v1/admin/settings", `{"jellyfinApiKey":"jfkey"}`, admin)
	if resp.StatusCode != 200 || !strings.Contains(body, `"jellyfinApiKeyConfigured":true`) || strings.Contains(body, "jfkey") ||
		strings.Contains(body, "token=") || !strings.Contains(body, `"webhookTokenConfigured":true`) {
		t.Fatalf("settings = %d %s", resp.StatusCode, body)
	}

	if resp, _ := call(t, app, "POST", "/api/v1/admin/sync/library-sync", "", admin); resp.StatusCode != http.StatusAccepted {
		t.Fatalf("sync = %d", resp.StatusCode)
	}
	waitFor(t, "library sync", func() bool {
		_, b := call(t, app, "GET", "/api/v1/admin/sync", "", admin)
		return strings.Contains(b, `"name":"library-sync"`) && strings.Contains(b, `"status":"ok"`)
	})
	_, body = call(t, app, "GET", "/api/v1/admin/sync", "", admin)
	if !strings.Contains(body, `"movies":1`) || !strings.Contains(body, `"shows":1`) || !strings.Contains(body, "1 without a TMDB id") || !strings.Contains(body, "10 episodes") {
		t.Fatalf("sync status = %s", body)
	}
	_ = st

	// lists: movie One (tmdb 1) and show Two (tmdb 2) are available
	_, body = call(t, app, "GET", "/api/v1/discover/trending", "", bob)
	var l media.List
	_ = json.Unmarshal([]byte(body), &l)
	if len(l.Items) != 2 || l.Items[0].Availability != "available" || l.Items[1].Availability != "available" {
		t.Fatalf("trending availability = %s", body)
	}
	// detail: movie available, show partial (season 1 of 2 present)
	_, body = call(t, app, "GET", "/api/v1/media/movie/1", "", bob)
	var md media.Detail
	_ = json.Unmarshal([]byte(body), &md)
	if md.Availability != "available" || md.Recommendations[0].Availability != "none" {
		t.Fatalf("movie detail availability = %s", md.Availability)
	}
	if md.Budget != 63000000 || md.Revenue != 463517383 || len(md.Studios) != 2 || md.Studios[0] != "Warner Bros." {
		t.Fatalf("budget/revenue/studios = %d %d %v", md.Budget, md.Revenue, md.Studios)
	}
	if md.TrailerKey != "OFFICIAL001" || md.CollectionBackdropPath != "/sagab.jpg" {
		t.Fatalf("trailer/collection backdrop = %q %q", md.TrailerKey, md.CollectionBackdropPath)
	}
	if want := jf.URL + "/web/#/details?id=aaaa0000000000000000000000000001"; md.WatchURL != want {
		t.Fatalf("watch url = %q, want %q", md.WatchURL, want)
	}
	// a public URL (what browsers can reach) replaces the internal one in links
	call(t, app, "PUT", "/api/v1/admin/settings", `{"jellyfinPublicUrl":"https://jf.example.org/"}`, admin)
	_, body = call(t, app, "GET", "/api/v1/media/movie/1", "", bob)
	if !strings.Contains(body, `"watchUrl":"https://jf.example.org/web/#/details?id=aaaa0000000000000000000000000001"`) {
		t.Fatalf("public watch url: %s", body)
	}
	if resp, _ := call(t, app, "PUT", "/api/v1/admin/settings", `{"jellyfinPublicUrl":"ftp://x"}`, admin); resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("bad public url = %d", resp.StatusCode)
	}
	_, body = call(t, app, "GET", "/api/v1/media/tv/2", "", bob)
	var td media.Detail
	_ = json.Unmarshal([]byte(body), &td)
	if td.Availability != "partial" {
		t.Fatalf("tv detail availability = %q", td.Availability)
	}
	if len(td.Seasons) != 2 || td.Seasons[0].LibraryEpisodes != 10 || td.Seasons[1].LibraryEpisodes != 0 {
		t.Fatalf("per-season library counts = %+v", td.Seasons)
	}
	// a season the library already holds cannot be requested; "every season" asks only for what is missing
	if resp, _ := call(t, app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[1]}`, bob); resp.StatusCode != http.StatusConflict {
		t.Fatalf("request of a complete season = %d", resp.StatusCode)
	}
	if resp, body := call(t, app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2}`, bob); resp.StatusCode != http.StatusCreated || strings.Contains(body, `"season":1`) {
		t.Fatalf("request of every missing season = %d %s", resp.StatusCode, body)
	}
}

func TestHistorySyncAndWebhook(t *testing.T) {
	t.Parallel()
	jf := fakeJellyfin(t)
	app, st, _ := newAppFull(t)
	admin := loginAs(t, app, jf.URL, "alice", "secret")
	_, body := call(t, app, "PUT", "/api/v1/admin/settings", `{"jellyfinApiKey":"jfkey"}`, admin)
	var settings struct {
		WebhookPath  string `json:"webhookPath"`
		WebhookToken string `json:"webhookToken"`
	}
	_ = json.Unmarshal([]byte(body), &settings)
	if settings.WebhookToken != "" || settings.WebhookPath != "/api/v1/hooks/jellyfin" || strings.Contains(body, "token=") {
		t.Fatalf("settings leak the webhook secret: %s", body)
	}
	settings.WebhookToken = revealSecret(t, app, admin, "jellyfin_webhook")
	settings.WebhookPath += "?token=" + settings.WebhookToken // the legacy query form still works
	const alice = "aaaaaaaabbbbccccddddeeeeeeeeeeee"
	ctx := context.Background()

	// history sync (also pulls the library first since it is empty)
	call(t, app, "POST", "/api/v1/admin/sync/history-sync", "", admin)
	waitFor(t, "history sync", func() bool {
		v, _ := st.HistoryVersion(ctx, alice)
		return v == 1
	})
	rows, _ := st.UserHistory(ctx, alice, 0)
	if len(rows) != 2 {
		t.Fatalf("history rows = %+v", rows)
	}
	byKey := map[string]store.WatchHistory{}
	for _, r := range rows {
		byKey[r.MediaType] = r
	}
	if m := byKey["movie"]; m.TMDBID != 1 || m.PlayCount != 2 {
		t.Fatalf("movie history = %+v", m)
	}
	if tv := byKey["tv"]; tv.TMDBID != 2 || tv.PlayCount != 2 || tv.LastPlayedAt != time.Date(2026, 9, 3, 10, 0, 0, 0, time.UTC).Unix() {
		t.Fatalf("tv history = %+v", tv) // 2 episodes aggregated to the show, unknown series skipped
	}

	// webhook: bad token rejected
	if resp, _ := call(t, app, "POST", "/api/v1/hooks/jellyfin?token=nope", `{"NotificationType":"PlaybackStop"}`); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad token = %d", resp.StatusCode)
	}
	// the secret also works as a header (no token in the address), a wrong or missing one does not
	for _, c := range []struct {
		header string
		want   int
	}{{settings.WebhookToken, http.StatusNoContent}, {"nope", http.StatusUnauthorized}, {"", http.StatusUnauthorized}} {
		req, _ := http.NewRequest("POST", app.URL+"/api/v1/hooks/jellyfin", strings.NewReader(`{"NotificationType":"ItemAdded"}`))
		req.Header.Set("Content-Type", "application/json")
		if c.header != "" {
			req.Header.Set("X-Tipsarr-Token", c.header)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != c.want {
			t.Fatalf("webhook header %q = %d, want %d", c.header, resp.StatusCode, c.want)
		}
	}
	// unchanged history: re-sync must NOT bump the version
	call(t, app, "POST", settings.WebhookPath, `{"NotificationType":"PlaybackStop","UserId":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}`)
	time.Sleep(300 * time.Millisecond)
	if v, _ := st.HistoryVersion(ctx, alice); v != 1 {
		t.Fatalf("version bumped without change: %d", v)
	}
	// a library event refreshes the library (debounced)
	if resp, _ := call(t, app, "POST", settings.WebhookPath, `{"NotificationType":"ItemAdded"}`); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("webhook = %d", resp.StatusCode)
	}
}

// testLimiter is the production limiter without the 1 s pause after a failure.
func testLimiter(st *store.Store) *auth.Limiter {
	l := auth.NewLimiter(st)
	l.FailWait = 0
	return l
}

// revealSecret reads an admin secret through POST /admin/secrets/{name}/reveal.
func revealSecret(t *testing.T, app *httptest.Server, admin *http.Cookie, name string) string {
	t.Helper()
	resp, body := call(t, app, "POST", "/api/v1/admin/secrets/"+name+"/reveal", "", admin)
	var v struct{ Value string }
	if err := json.Unmarshal([]byte(body), &v); resp.StatusCode != 200 || err != nil {
		t.Fatalf("reveal %s = %d %s", name, resp.StatusCode, body)
	}
	return v.Value
}

// The Jellyfin plugin's Generic destination posts JSON as text/plain: it is accepted, the token is
// still checked, and a valid webhook is recorded for the admin's "last received" (issue #72).
func TestJellyfinWebhookPlainTextAndLastReceived(t *testing.T) {
	t.Parallel()
	jf := fakeJellyfin(t)
	app, _, _ := newAppFull(t)
	admin := loginAs(t, app, jf.URL, "alice", "secret")
	call(t, app, "PUT", "/api/v1/admin/settings", `{"jellyfinApiKey":"jfkey"}`, admin)
	token := revealSecret(t, app, admin, "jellyfin_webhook")
	lastAt := func() int64 {
		_, body := call(t, app, "GET", "/api/v1/admin/settings", "", admin)
		var s struct {
			WebhookLastAt int64 `json:"webhookLastAt"`
		}
		_ = json.Unmarshal([]byte(body), &s)
		return s.WebhookLastAt
	}
	post := func(token, contentType string) int {
		req, _ := http.NewRequest("POST", app.URL+"/api/v1/hooks/jellyfin", strings.NewReader(`{"NotificationType":"ItemAdded"}`))
		req.Header.Set("Content-Type", contentType)
		req.Header.Set("X-Tipsarr-Token", token)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	if got := lastAt(); got != 0 {
		t.Fatalf("last received before any webhook = %d", got)
	}
	if got := post("nope", "text/plain; charset=utf-8"); got != http.StatusUnauthorized {
		t.Fatalf("text/plain with a wrong token = %d", got)
	}
	if got := lastAt(); got != 0 {
		t.Fatalf("a rejected webhook was recorded: %d", got)
	}
	if got := post(token, "text/plain; charset=utf-8"); got != http.StatusNoContent {
		t.Fatalf("text/plain webhook = %d", got)
	}
	if got := lastAt(); got == 0 {
		t.Fatal("valid webhook not recorded")
	}
}

// An unknown API path or a non-GET request never gets the SPA (200 + HTML): a webhook posted to a wrong
// address must fail visibly (issue #72).
func TestUnknownAPIPathIsNotTheSPA(t *testing.T) {
	t.Parallel()
	app, _, _ := newAppFull(t)
	for _, c := range []struct{ method, path string }{
		{"POST", "/api/hooks/jellyfin"},
		{"GET", "/api/nope"},
		{"POST", "/some/page"},
		{"GET", "/api/v1/nope"},
	} {
		req, _ := http.NewRequest(c.method, app.URL+c.path, strings.NewReader(`{}`))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusNotFound && resp.StatusCode != http.StatusMethodNotAllowed {
			t.Errorf("%s %s = %d, want 404 or 405", c.method, c.path, resp.StatusCode)
		}
	}
}
