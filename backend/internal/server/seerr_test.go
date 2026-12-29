package server_test

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/perms"
)

const seerrBase = "/seerr/api/v1"

func seerrLogin(t *testing.T, e *env, path, body string) (*http.Cookie, map[string]any) {
	t.Helper()
	resp, out := call(t, e.app, "POST", seerrBase+path, body)
	for _, c := range resp.Cookies() {
		if c.Name == "connect.sid" && resp.StatusCode == 200 {
			return c, asObj(t, out)
		}
	}
	t.Fatalf("sign-in %s = %d %s", path, resp.StatusCode, out)
	return nil, nil
}

func asObj(t *testing.T, body string) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal([]byte(body), &m); err != nil {
		t.Fatalf("not an object: %v: %s", err, body)
	}
	return m
}

func seerrGet(t *testing.T, e *env, path string, c *http.Cookie) map[string]any {
	t.Helper()
	resp, body := call(t, e.app, "GET", seerrBase+path, "", c)
	if resp.StatusCode != 200 {
		t.Fatalf("GET %s = %d %s", path, resp.StatusCode, body)
	}
	return asObj(t, body)
}

func num(v any) int { f, _ := v.(float64); return int(f) }

func TestSeerrSignIn(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, webAdmin, _ := setupUsers(t, e)

	// what the Moonfin plugin's "Test" button reads
	if resp, body := call(t, e.app, "GET", seerrBase+"/status", ""); resp.StatusCode != 200 || asObj(t, body)["version"] == "" {
		t.Fatalf("status = %d %s", resp.StatusCode, body)
	}
	// no session, or the web app's cookie: refused
	if resp, _ := call(t, e.app, "GET", seerrBase+"/auth/me", ""); resp.StatusCode != 403 {
		t.Fatalf("anonymous me = %d", resp.StatusCode)
	}
	if resp, _ := call(t, e.app, "GET", seerrBase+"/auth/me", "", webAdmin); resp.StatusCode != 403 {
		t.Fatalf("web cookie = %d", resp.StatusCode)
	}
	if resp, body := call(t, e.app, "POST", seerrBase+"/auth/jellyfin", `{"username":"bob","password":"no"}`); resp.StatusCode != 401 || len(resp.Cookies()) != 0 || asObj(t, body)["message"] == nil {
		t.Fatalf("bad password = %d %s", resp.StatusCode, body)
	}

	admin, me := seerrLogin(t, e, "/auth/jellyfin", `{"username":"alice","password":"secret"}`)
	if num(me["permissions"]) != 2 || num(me["id"]) <= 1 || !admin.HttpOnly {
		t.Fatalf("admin = %v %v", me, admin)
	}
	bob, me := seerrLogin(t, e, "/auth/jellyfin/quickconnect/authenticate", `{"secret":"good"}`)
	p := num(me["permissions"])
	if p&2 != 0 || p&int(perms.Request) == 0 || p&int(perms.Request4K) != 0 || p > 1<<31-1 {
		t.Fatalf("bob's permissions = %d", p)
	}
	if again := seerrGet(t, e, "/auth/me", bob); num(again["id"]) != num(me["id"]) {
		t.Fatalf("the id of a person changed: %v then %v", me["id"], again["id"])
	}
	if resp, _ := call(t, e.app, "POST", seerrBase+"/auth/jellyfin/quickconnect/authenticate", `{"secret":"bad"}`); resp.StatusCode != 401 {
		t.Fatalf("unapproved secret = %d", resp.StatusCode)
	}
	if resp, body := call(t, e.app, "POST", seerrBase+"/auth/jellyfin/quickconnect/initiate", `{}`); resp.StatusCode != 200 || asObj(t, body)["secret"] != "good" {
		t.Fatalf("initiate = %d %s", resp.StatusCode, body)
	}

	// someone else's quota is for people who manage users
	aliceID := strconv.Itoa(num(seerrGet(t, e, "/auth/me", admin)["id"]))
	if resp, _ := call(t, e.app, "GET", seerrBase+"/user/"+aliceID+"/quota", "", bob); resp.StatusCode != 403 {
		t.Fatalf("quota of another = %d", resp.StatusCode)
	}
	if q := seerrGet(t, e, "/user/"+strconv.Itoa(num(me["id"]))+"/quota", bob); q["movie"] == nil || q["tv"] == nil {
		t.Fatalf("quota = %v", q)
	}

	call(t, e.app, "POST", seerrBase+"/auth/logout", "", bob)
	if resp, _ := call(t, e.app, "GET", seerrBase+"/auth/me", "", bob); resp.StatusCode != 403 {
		t.Fatalf("after logout = %d", resp.StatusCode)
	}
	// an unknown part of the API is a JSON 404, never the web app
	if resp, body := call(t, e.app, "GET", seerrBase+"/settings/radarr", "", admin); resp.StatusCode != 404 || asObj(t, body)["message"] == nil {
		t.Fatalf("unknown = %d %s", resp.StatusCode, body)
	}
}

func TestSeerrBrowse(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	setupUsers(t, e)
	putInLibrary(t, e, "movie", 1)
	bob, _ := seerrLogin(t, e, "/auth/local", `{"email":"bob","password":"hunter2"}`)

	l := seerrGet(t, e, "/discover/trending?page=1", bob)
	first := l["results"].([]any)[0].(map[string]any)
	if num(l["totalPages"]) != 3 || first["mediaType"] != "movie" || first["posterPath"] != "/p1.jpg" || num(first["mediaInfo"].(map[string]any)["status"]) != 5 {
		t.Fatalf("trending = %v", l)
	}
	if second := l["results"].([]any)[1].(map[string]any); second["mediaInfo"] != nil || second["firstAirDate"] != "2023-05-06" {
		t.Fatalf("unknown title = %v", second)
	}
	m := seerrGet(t, e, "/movie/1", bob)
	videos := m["relatedVideos"].([]any)
	if m["title"] != "Movie One" || m["collection"].(map[string]any)["name"] != "Saga" || len(videos) != 3 ||
		videos[0].(map[string]any)["url"] != "https://www.youtube.com/watch?v=abc123" || m["mediaInfo"].(map[string]any)["jellyfinMediaId"] != "libmovie" {
		t.Fatalf("movie = %v", m)
	}
	if c := seerrGet(t, e, "/collection/9", bob); len(c["parts"].([]any)) != 4 {
		t.Fatalf("collection = %v", c)
	}
	if s := seerrGet(t, e, "/search?query=movie%20one&page=1", bob); len(s["results"].([]any)) != 2 {
		t.Fatalf("search = %v", s)
	}
	if a := seerrGet(t, e, "/media?filter=allavailable&sort=mediaAdded&take=20&skip=0", bob); num(a["results"].([]any)[0].(map[string]any)["tmdbId"]) != 1 {
		t.Fatalf("recently added = %v", a)
	}
	if resp, _ := call(t, e.app, "GET", seerrBase+"/movie/404", "", bob); resp.StatusCode != 404 {
		t.Fatalf("missing movie = %d", resp.StatusCode)
	}

	if resp, body := call(t, e.app, "POST", seerrBase+"/watchlist", `{"tmdbId":5,"mediaType":"movie"}`, bob); resp.StatusCode != 201 {
		t.Fatalf("watchlist add = %d %s", resp.StatusCode, body)
	}
	if w := seerrGet(t, e, "/discover/watchlist?page=1", bob); num(w["totalResults"]) != 1 || seerrGet(t, e, "/movie/5", bob)["onUserWatchlist"] != true {
		t.Fatalf("watchlist = %v", w)
	}
	if w := seerrGet(t, e, "/discover/watchlist?page=9", bob); len(w["results"].([]any)) != 0 {
		t.Fatalf("page past the end = %v", w)
	}
	if resp, _ := call(t, e.app, "DELETE", seerrBase+"/watchlist/5?mediaType=movie", "", bob); resp.StatusCode != 204 {
		t.Fatalf("watchlist remove = %d", resp.StatusCode)
	}
}

func TestSeerrRequests(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, webAdmin, _ := setupUsers(t, e)
	radarr := newFakeArr(t, "radarr")
	addInstance(t, e, webAdmin, "radarr", radarr)
	admin, _ := seerrLogin(t, e, "/auth/jellyfin", `{"username":"alice","password":"secret"}`)
	bob, me := seerrLogin(t, e, "/auth/jellyfin", `{"username":"bob","password":"hunter2"}`)
	bobID := num(me["id"])
	if created, _ := me["createdAt"].(string); created == "" || strings.HasPrefix(created, "1970") || me["updatedAt"] != me["createdAt"] {
		t.Fatalf("dates of an account = %v", me)
	}

	if resp, _ := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":5,"mediaType":"movie","is4k":true}`, bob); resp.StatusCode != 403 {
		t.Fatalf("4K request = %d", resp.StatusCode)
	}
	resp, body := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":5,"mediaType":"movie","is4k":false}`, bob)
	req := asObj(t, body)
	if resp.StatusCode != 201 || num(req["status"]) != 1 || num(req["requestedBy"].(map[string]any)["id"]) != bobID || num(req["media"].(map[string]any)["status"]) != 2 {
		t.Fatalf("create = %d %s", resp.StatusCode, body)
	}
	if len(radarr.writes()) != 0 {
		t.Fatalf("a pending request reached Radarr: %v", radarr.writes())
	}
	id := strconv.Itoa(num(req["id"]))
	if resp, _ := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":5,"mediaType":"movie"}`, bob); resp.StatusCode != 409 {
		t.Fatalf("duplicate = %d", resp.StatusCode)
	}
	if resp, _ := call(t, e.app, "POST", seerrBase+"/request/"+id+"/approve", "", bob); resp.StatusCode != 403 {
		t.Fatalf("bob approves = %d", resp.StatusCode)
	}

	l := seerrGet(t, e, "/request?take=20&skip=0&filter=pending&requestedBy="+strconv.Itoa(bobID), admin)
	if num(l["pageInfo"].(map[string]any)["results"]) != 1 {
		t.Fatalf("list = %v", l)
	}
	if l := seerrGet(t, e, "/request?requestedBy=99999", admin); len(l["results"].([]any)) != 0 {
		t.Fatalf("unknown person = %v", l)
	}
	if c := seerrGet(t, e, "/request/count", admin); num(c["pending"]) != 1 || num(c["movie"]) != 1 || num(c["tv"]) != 0 {
		t.Fatalf("count = %v", c)
	}
	if resp, body := call(t, e.app, "POST", seerrBase+"/request/"+id+"/approve", "", admin); resp.StatusCode != 200 || num(asObj(t, body)["status"]) != 2 {
		t.Fatalf("approve = %d %s", resp.StatusCode, body)
	}
	if w := radarr.writes(); len(w) != 1 || w[0] != "POST /movie" {
		t.Fatalf("writes = %v", w)
	}
	info := seerrGet(t, e, "/movie/5", bob)["mediaInfo"].(map[string]any)
	if num(info["status"]) != 3 || len(info["requests"].([]any)) != 1 {
		t.Fatalf("mediaInfo = %v", info)
	}

	// the instance, without its address or key; bob may not pick a folder
	_, body = call(t, e.app, "GET", seerrBase+"/service/radarr", "", bob)
	if strings.Contains(body, "rk") || strings.Contains(body, radarr.srv.URL) || !strings.Contains(body, `"isDefault":true`) {
		t.Fatalf("service = %s", body)
	}
	if d := seerrGet(t, e, "/service/radarr/0", bob); len(d["profiles"].([]any)) == 0 || len(d["rootFolders"].([]any)) != 0 {
		t.Fatalf("service detail = %v", d)
	}
	if _, body := call(t, e.app, "GET", seerrBase+"/service/sonarr", "", bob); strings.TrimSpace(body) != "[]" {
		t.Fatalf("no Sonarr = %s", body)
	}
	if resp, _ := call(t, e.app, "DELETE", seerrBase+"/request/"+id, "", admin); resp.StatusCode != 204 {
		t.Fatalf("delete = %d", resp.StatusCode)
	}
}

func TestSeerrShowSeasonsAndIssues(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	setupUsers(t, e)
	bob, _ := seerrLogin(t, e, "/auth/jellyfin", `{"username":"bob","password":"hunter2"}`)

	if resp, _ := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":2,"mediaType":"tv","seasons":[]}`, bob); resp.StatusCode != 400 {
		t.Fatalf("no season picked = %d, must not mean all", resp.StatusCode)
	}
	resp, body := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":2,"mediaType":"tv","seasons":[2]}`, bob)
	if resp.StatusCode != 201 || num(asObj(t, body)["seasonCount"]) != 1 {
		t.Fatalf("season 2 = %d %s", resp.StatusCode, body)
	}
	show := seerrGet(t, e, "/tv/2", bob)
	seasons := show["mediaInfo"].(map[string]any)["seasons"].([]any)
	if len(show["seasons"].([]any)) != 2 || len(seasons) != 1 || num(seasons[0].(map[string]any)["seasonNumber"]) != 2 || num(seasons[0].(map[string]any)["status"]) != 2 {
		t.Fatalf("show = %v", show)
	}
	resp, body = call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":2,"mediaType":"tv","seasons":"all"}`, bob)
	if resp.StatusCode != 201 || num(asObj(t, body)["seasons"].([]any)[0].(map[string]any)["seasonNumber"]) != 1 {
		t.Fatalf("the rest = %d %s", resp.StatusCode, body)
	}

	putInLibrary(t, e, "movie", 1)
	mediaID := num(seerrGet(t, e, "/movie/1", bob)["mediaInfo"].(map[string]any)["id"])
	resp, body = call(t, e.app, "POST", seerrBase+"/issue", `{"issueType":3,"message":"No subtitles","mediaId":`+strconv.Itoa(mediaID)+`,"problemSeason":0,"problemEpisode":0}`, bob)
	if resp.StatusCode != 201 {
		t.Fatalf("issue = %d %s", resp.StatusCode, body)
	}
	path := "/issue/" + strconv.Itoa(num(asObj(t, body)["id"]))
	if resp, body := call(t, e.app, "POST", seerrBase+path+"/comment", `{"message":"Still none"}`, bob); resp.StatusCode != 200 || len(asObj(t, body)["comments"].([]any)) != 2 {
		t.Fatalf("comment = %d %s", resp.StatusCode, body)
	}
	if resp, body := call(t, e.app, "POST", seerrBase+path+"/resolved", "", bob); resp.StatusCode != 200 || num(asObj(t, body)["status"]) != 2 {
		t.Fatalf("resolve = %d %s", resp.StatusCode, body)
	}
	if l := seerrGet(t, e, "/issue?filter=resolved&take=20", bob); num(l["results"].([]any)[0].(map[string]any)["issueType"]) != 3 {
		t.Fatalf("issues = %v", l)
	}
	if c := seerrGet(t, e, "/issue/count", bob); num(c["closed"]) != 1 || num(c["subtitles"]) != 1 || num(c["open"]) != 0 {
		t.Fatalf("issue count = %v", c)
	}
}

func TestSeerrQuotaMessage(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	setupUsers(t, e)
	bob, _ := seerrLogin(t, e, "/auth/jellyfin", `{"username":"bob","password":"hunter2"}`)
	for k, v := range map[string]string{"quota.movie.limit": "1", "quota.movie.days": "7"} {
		if err := e.st.SetSetting(t.Context(), k, v); err != nil {
			t.Fatal(err)
		}
	}
	call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":5,"mediaType":"movie"}`, bob)
	resp, body := call(t, e.app, "POST", seerrBase+"/request", `{"mediaId":7,"mediaType":"movie"}`, bob)
	if msg, _ := asObj(t, body)["message"].(string); resp.StatusCode != 403 || !strings.Contains(strings.ToLower(msg), "quota") {
		t.Fatalf("over quota = %d %s", resp.StatusCode, body)
	}
}
