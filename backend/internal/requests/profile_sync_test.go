package requests

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/clients/servarr"
	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/store/storetest"
)

// fakeRadarr serves one movie (id 42) with the given quality profile and root folder, plus an HD
// profile (4) and a 4K one (5).
func fakeRadarr(t *testing.T, profileID int, root string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/api/v3/movie/42":
			_, _ = w.Write([]byte(`{"id":42,"title":"M","tmdbId":603,"hasFile":false,"monitored":true,` +
				`"qualityProfileId":` + itoa(profileID) + `,"rootFolderPath":` + q(root) + `}`))
		case "/api/v3/movie": // the import reads the whole list
			_, _ = w.Write([]byte(`[` + `{"id":42,"title":"M","tmdbId":603,"hasFile":false,"monitored":true,` +
				`"qualityProfileId":` + itoa(profileID) + `,"rootFolderPath":` + q(root) + `}]`))
		case "/api/v3/qualityprofile":
			_, _ = w.Write([]byte(`[{"id":4,"name":"HD","items":[{"quality":{"resolution":1080},"allowed":true}]},` +
				`{"id":5,"name":"4K","items":[{"quality":{"resolution":2160},"allowed":true}]}]`))
		default:
			_, _ = w.Write([]byte(`{}`))
		}
	}))
}

func itoa(n int) string { return strconv.Itoa(n) }
func q(s string) string { return strconv.Quote(s) }

// An imported title keeps the profile and root folder Radarr has for it, not the instance default
// (issue #109): the UHD flag follows the profile.
func TestImportKeepsServarrProfile(t *testing.T) {
	t.Parallel()
	st := storetest.Open(t)
	ctx := context.Background()
	srv := fakeRadarr(t, 5, "/movies")
	defer srv.Close()
	if err := st.SaveServarr(ctx, &store.ServarrInstance{ID: "r1", Kind: servarr.KindRadarr, Name: "R", URL: srv.URL, APIKey: "key"}); err != nil {
		t.Fatal(err)
	}
	s := New(st, media.New(st, ""), events.New(), nil, false)
	s.newServarr = func(*store.ServarrInstance) *servarr.Client {
		return servarr.New(servarr.KindRadarr, srv.URL, "key", false)
	}
	if _, err := s.ImportFromServarr(ctx); err != nil {
		t.Fatal(err)
	}
	rows, _, err := st.ListRequests(ctx, store.RequestFilter{})
	if err != nil || len(rows) != 1 {
		t.Fatalf("rows = %+v %v", rows, err)
	}
	r := rows[0]
	if r.ProfileID != 5 || r.RootFolder != "/movies" || r.UHD != 1 || r.Source != servarr.KindRadarr || r.Status != store.StatusApproved {
		t.Fatalf("imported = %+v", r)
	}
}

// A profile changed in Radarr behind Tipsarr's back is picked up on the next poll, and the UHD flag
// is recomputed with it.
func TestPollSyncsChangedProfile(t *testing.T) {
	t.Parallel()
	st := storetest.Open(t)
	ctx := context.Background()
	srv := fakeRadarr(t, 5, "/movies")
	defer srv.Close()
	r := &store.Request{ID: "r1", MediaType: "movie", TMDBID: 603, Title: "M", Status: store.StatusApproved,
		InstanceID: "r1", ServarrID: 42, ProfileID: 4, RootFolder: "/old"} // the HD profile, once
	if _, err := st.DB.NewInsert().Model(r).Exec(ctx); err != nil {
		t.Fatal(err)
	}
	s := New(st, nil, events.New(), nil, false)
	c := servarr.New(servarr.KindRadarr, srv.URL, "key", false)
	if err := s.pollOne(ctx, c, r, nil); err != nil {
		t.Fatal(err)
	}
	got, err := st.GetRequest(ctx, "r1")
	if err != nil {
		t.Fatal(err)
	}
	if got.ProfileID != 5 || got.RootFolder != "/movies" || got.UHD != 1 || got.Status != store.StatusApproved {
		t.Fatalf("after poll = %+v", got)
	}
}

// The profile Radarr already has (the one Tipsarr sent the request with): no write at all.
func TestPollLeavesUnchangedProfile(t *testing.T) {
	t.Parallel()
	st := storetest.Open(t)
	ctx := context.Background()
	srv := fakeRadarr(t, 4, "/movies")
	defer srv.Close()
	r := &store.Request{ID: "r1", MediaType: "movie", TMDBID: 603, Title: "M", Status: store.StatusApproved,
		InstanceID: "r1", ServarrID: 42, ProfileID: 4, RootFolder: "/movies", UpdatedAt: 1000}
	if _, err := st.DB.NewInsert().Model(r).Exec(ctx); err != nil {
		t.Fatal(err)
	}
	s := New(st, nil, events.New(), nil, false)
	c := servarr.New(servarr.KindRadarr, srv.URL, "key", false)
	if err := s.pollOne(ctx, c, r, nil); err != nil {
		t.Fatal(err)
	}
	got, err := st.GetRequest(ctx, "r1")
	if err != nil {
		t.Fatal(err)
	}
	if got.ProfileID != 4 || got.RootFolder != "/movies" || got.UpdatedAt != 1000 {
		t.Fatalf("unchanged profile was written: %+v", got)
	}
}
