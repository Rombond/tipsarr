package server_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/clients/tvdb"
)

type fakeTVDB struct {
	srv   *httptest.Server
	block atomic.Bool // refuses Tipsarr's key too
	down  atomic.Bool
	calls atomic.Int32
}

// newFakeTVDB knows Bleach as TVDB numbers it (see bleachCounts) and accepts Tipsarr's key and "good".
func newFakeTVDB(t *testing.T) *fakeTVDB {
	f := &fakeTVDB{}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.calls.Add(1)
		if f.down.Load() {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		if r.URL.Path == "/login" {
			var b struct{ Apikey string }
			_ = json.NewDecoder(r.Body).Decode(&b)
			if b.Apikey != "good" && (b.Apikey != tvdb.ProjectKey || f.block.Load()) {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_, _ = w.Write([]byte(`{"data":{"token":"tok"}}`))
			return
		}
		if r.URL.Path != "/series/74796/episodes/default" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		var eps []string
		for n, c := range bleachCounts {
			if v := r.URL.Query().Get("season"); v != "" && v != strconv.Itoa(n) {
				continue
			}
			for e := 1; e <= c; e++ {
				eps = append(eps, fmt.Sprintf(`{"seasonNumber":%d,"number":%d,"name":"TVDB %dx%d","aired":"%s","runtime":24,"image":"https://artworks.thetvdb.com/banners/episodes/74796/%d.jpg"}`, n, e, n, e, bleachFirstAired(n), n*100+e))
			}
		}
		_, _ = w.Write([]byte(`{"data":{"series":{"originalLanguage":"eng"},"episodes":[` + strings.Join(eps, ",") + `]},"links":{"next":null}}`))
	}))
	t.Cleanup(f.srv.Close)
	return f
}

func rawSeason(t *testing.T, e *env, c *http.Cookie, n int) string {
	t.Helper()
	resp, body := call(t, e.app, "GET", fmt.Sprintf("/api/v1/media/tv/30984/seasons/%d", n), "", c)
	if resp.StatusCode != 200 {
		t.Fatalf("season %d = %d %s", n, resp.StatusCode, body)
	}
	return body
}

// The key is checked, never returned, and removable.
func TestTVDBKeySetting(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, _ := setupUsers(t, e)
	tv := newFakeTVDB(t)
	e.reqs.SetTVDB(tvdb.New(tv.srv.URL), "")
	put := func(key string) (int, string) {
		resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"tvdbApiKey":"`+key+`"}`, admin)
		return resp.StatusCode, body
	}
	if code, body := put("wrong"); code != 422 || !strings.Contains(body, "tvdb_key_invalid") {
		t.Fatalf("wrong key = %d %s", code, body)
	}
	if code, body := put(" good "); code != 200 || !strings.Contains(body, `"tvdbKeyConfigured":true`) || strings.Contains(body, "good") {
		t.Fatalf("good key = %d %s", code, body)
	}
	if code, body := put(""); code != 200 || !strings.Contains(body, `"tvdbKeyConfigured":false`) {
		t.Fatalf("cleared = %d %s", code, body)
	}
	tv.down.Store(true) // TheTVDB down says nothing about the key
	if code, body := put("good"); code != 200 || !strings.Contains(body, `"tvdbKeyConfigured":true`) {
		t.Fatalf("saved while down = %d %s", code, body)
	}
}

// A show Sonarr does not track has its seasons counted and listed; turned off, nothing changes.
func TestTVDBUntracked(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	sonarr, tv := newFakeBleachSonarr(t), newFakeTVDB(t)
	addBleachSonarr(t, e, admin, sonarr)

	if sd := bleachSeason(t, e, bob, 5); len(sd.Episodes) != 0 {
		t.Fatalf("off: %d episodes", len(sd.Episodes))
	}

	e.reqs.SetTVDB(tvdb.New(tv.srv.URL), "") // Tipsarr's own key
	d := bleachDetail(t, e, bob)
	if d.SeasonNumbering != "tvdb" || !d.SeasonNumberingDiffers || regular(d) != 17 || d.Seasons[5].EpisodeCount != 18 || d.Seasons[17].Name != "Thousand-Year Blood War" {
		t.Fatalf("detail = %+v", d)
	}
	sd := bleachSeason(t, e, bob, 5)
	if len(sd.Episodes) != 18 || sd.Episodes[0].Name != "TVDB 5x1" || sd.Episodes[0].State != "" {
		t.Fatalf("S5 = %+v", sd)
	}
	body := rawSeason(t, e, bob, 5)
	if !strings.Contains(body, `"source":"tvdb"`) || !strings.Contains(body, `"stillPath":"/tvdb_e_74796_501.jpg"`) {
		t.Fatalf("S5 = %s", body)
	}
	calls := tv.calls.Load()
	rawSeason(t, e, bob, 5)
	if tv.calls.Load() != calls {
		t.Fatal("the season must come from the cache")
	}
	if w := sonarr.writes(); len(w) != 0 {
		t.Fatalf("reads only: %v", w)
	}
}

// Tracked show: TheTVDB lists the episodes, Sonarr still says what it has. Down: back to Sonarr and TMDB.
func TestTVDBTrackedAndDown(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	sonarr, tv := newFakeBleachSonarr(t), newFakeTVDB(t)
	sonarr.tracked.Store(true)
	addBleachSonarr(t, e, admin, sonarr)
	e.reqs.SetTVDB(tvdb.New(tv.srv.URL), "good")

	sd := bleachSeason(t, e, bob, 5)
	if len(sd.Episodes) != 18 || sd.Episodes[0].Name != "TVDB 5x1" || sd.Episodes[0].State != "available" || sd.Episodes[1].State != "missing" {
		t.Fatalf("S5 = %+v", sd)
	}
	tv.down.Store(true)
	if sd := bleachSeason(t, e, bob, 6); len(sd.Episodes) != 2 || sd.Episodes[0].Name != "Arc 6 episode 1" {
		t.Fatalf("S6 without TheTVDB = %+v", sd)
	}
	calls := tv.calls.Load()
	if sd := bleachSeason(t, e, bob, 17); len(sd.Episodes) != 3 || sd.Episodes[0].Name != "The Blood Warfare" {
		t.Fatalf("S17 without TheTVDB = %+v", sd)
	}
	if tv.calls.Load() != calls {
		t.Fatal("a failing TheTVDB must be left alone for a while")
	}
	if sd := bleachSeason(t, e, bob, 5); len(sd.Episodes) != 18 {
		t.Fatalf("S5 from the cache = %d episodes", len(sd.Episodes))
	}
}

// No Sonarr at all: TheTVDB alone gives the seasons.
func TestTVDBWithoutSonarr(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, _, bob := setupUsers(t, e)
	e.reqs.SetTVDB(tvdb.New(newFakeTVDB(t).srv.URL), "good")
	if d := bleachDetail(t, e, bob); d.SeasonNumbering != "tvdb" || regular(d) != 17 {
		t.Fatalf("detail = %+v", d)
	}
	if sd := bleachSeason(t, e, bob, 17); len(sd.Episodes) != 50 || sd.Name != "Thousand-Year Blood War" {
		t.Fatalf("S17 = %+v", sd)
	}
}

func tvdbStatus(t *testing.T, e *env, admin *http.Cookie) string {
	t.Helper()
	_, body := call(t, e.app, "GET", "/api/v1/admin/settings", "", admin)
	var b struct{ TVDBStatus string }
	if err := json.Unmarshal([]byte(body), &b); err != nil {
		t.Fatal(err)
	}
	return b.TVDBStatus
}

// TheTVDB blocks the key: people get Sonarr's data and no error, it is not asked again, and admins see why.
func TestTVDBKeyBlocked(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	sonarr, tv := newFakeBleachSonarr(t), newFakeTVDB(t)
	sonarr.tracked.Store(true)
	addBleachSonarr(t, e, admin, sonarr)
	if s := tvdbStatus(t, e, admin); s != "off" {
		t.Fatalf("status = %q, want off", s)
	}
	tv.block.Store(true)
	e.reqs.SetTVDB(tvdb.New(tv.srv.URL), "expired") // the host's key is refused too
	if s := tvdbStatus(t, e, admin); s != "ok" {
		t.Fatalf("status = %q, want ok", s)
	}
	if sd := bleachSeason(t, e, bob, 5); len(sd.Episodes) != 2 || sd.Episodes[0].Name != "Arc 5 episode 1" {
		t.Fatalf("S5 = %+v", sd)
	}
	calls := tv.calls.Load()
	bleachSeason(t, e, bob, 6)
	if calls != 2 || tv.calls.Load() != calls {
		t.Fatalf("calls = %d then %d, want 2 and no more", calls, tv.calls.Load())
	}
	if s := tvdbStatus(t, e, admin); s != "refused" {
		t.Fatalf("status = %q, want refused", s)
	}
	// a working key saved by the admin brings it back at once
	if resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"tvdbApiKey":"good"}`, admin); resp.StatusCode != 200 || !strings.Contains(body, `"tvdbStatus":"ok"`) {
		t.Fatalf("new key = %d %s", resp.StatusCode, body)
	}
	if sd := bleachSeason(t, e, bob, 6); len(sd.Episodes) != 22 {
		t.Fatalf("S6 = %d episodes", len(sd.Episodes))
	}
}

// A refused key of the host does not stop TheTVDB: Tipsarr's own key takes over.
func TestTVDBOwnKeyRefused(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	e.reqs.SetTVDB(tvdb.New(newFakeTVDB(t).srv.URL), "expired")
	if sd := bleachSeason(t, e, bob, 5); len(sd.Episodes) != 18 {
		t.Fatalf("S5 = %d episodes", len(sd.Episodes))
	}
	if s := tvdbStatus(t, e, admin); s != "ok" {
		t.Fatalf("status = %q", s)
	}
}
