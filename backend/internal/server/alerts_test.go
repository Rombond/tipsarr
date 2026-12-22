package server_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

type refreshCounter struct{ n atomic.Int32 }

func (r *refreshCounter) QueueLibrary() { r.n.Add(1) }

// The "now available" webhook (and push) must not go out before the library shows the title, but must
// never be lost: after the hold it goes out anyway, and each alert goes out once.
func TestAvailableAlertWaitsForTheLibrary(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, admin, bob := setupUsers(t, e)
	radarr, sonarr := newFakeArr(t, "radarr"), newFakeArr(t, "sonarr")
	addInstance(t, e, admin, "radarr", radarr)
	addInstance(t, e, admin, "sonarr", sonarr)
	ctx := context.Background()

	refresh := &refreshCounter{}
	e.reqs.SetLibrary(refresh)
	now := time.Date(2026, 10, 11, 12, 0, 0, 0, time.UTC)
	e.reqs.SetClock(func() time.Time { return now })

	var mu sync.Mutex
	var titles []string
	recv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		var body struct {
			Request struct {
				Title string `json:"title"`
				ID    string `json:"id"`
			} `json:"request"`
		}
		_ = json.Unmarshal(b, &body)
		mu.Lock()
		titles = append(titles, body.Request.ID)
		mu.Unlock()
	}))
	defer recv.Close()
	call(t, e.app, "POST", "/api/v1/admin/webhooks", `{"name":"w","url":"`+recv.URL+`","events":["media.available"],"enabled":true}`, admin)
	delivered := func() int { mu.Lock(); defer mu.Unlock(); return len(titles) }

	// movie: the file arrives, the request is available at once, the alert waits
	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, bob)
	movie := decodeReq(t, body)
	call(t, e.app, "POST", "/api/v1/requests/"+movie.ID+"/approve", `{}`, admin)
	radarr.hasFile.Store(true)
	e.reqs.Poll(ctx)
	if _, b := call(t, e.app, "GET", "/api/v1/requests/"+movie.ID, "", bob); decodeReq(t, b).Status != "available" {
		t.Fatalf("movie not available: %s", b)
	}
	if refresh.n.Load() == 0 {
		t.Fatal("finished download did not ask for a library refresh")
	}
	now = now.Add(time.Minute)
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if n := delivered(); n != 0 {
		t.Fatalf("alert sent before the library had the title (%d)", n)
	}

	// the library sync sees the movie: the alert goes out, once
	if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}, nil); err != nil {
		t.Fatal(err)
	}
	e.reqs.Poll(ctx)
	waitFor(t, "alert after the library has the title", func() bool { return delivered() == 1 })
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if n := delivered(); n != 1 {
		t.Fatalf("alert sent %d times", n)
	}

	// show: the library never shows it, the alert still goes out after the hold
	_, body = call(t, e.app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[2]}`, admin)
	tv := decodeReq(t, body)
	sonarr.hasFile.Store(true)
	e.reqs.Poll(ctx)
	now = now.Add(9 * time.Minute)
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if n := delivered(); n != 1 {
		t.Fatalf("alert sent before the hold ran out (%d)", n)
	}
	now = now.Add(2 * time.Minute)
	e.reqs.Poll(ctx)
	waitFor(t, "alert after the hold", func() bool { return delivered() == 2 })
	_ = tv
}

type pushLog struct {
	mu       sync.Mutex
	subjects []string
}

func (p *pushLog) Send(ev notify.PushEvent) {
	if ev.Name != "request.available" {
		return
	}
	p.mu.Lock()
	p.subjects = append(p.subjects, ev.Subject)
	p.mu.Unlock()
}

// Finished seasons are announced before the whole request only when the rest has yet to air, and
// together (issue #114).
func TestSeasonAlerts(t *testing.T) {
	t.Parallel()
	const (
		missing = iota // aired, not on disk
		done
		airing
		empty // announced, no episode listed yet
	)
	type step struct {
		seasons []int // state of seasons 1..n in Sonarr
		restart bool  // the server restarted: what is only in memory is lost
		want    []string
	}
	const all = "Show Two"
	// Steps are 4 minutes apart (longer than the season hold), each with two polls: one reads Sonarr,
	// the next sends what is due. The title hold (1 minute here) is over by the following step.
	cases := []struct {
		name  string
		steps []step
	}{
		{"finished show, seasons far apart", []step{
			{seasons: []int{done, missing, missing}},
			{seasons: []int{done, done, missing}},
			{seasons: []int{done, done, missing}},
			{seasons: []int{done, done, done}},
			{want: []string{all}},
			{},
		}},
		{"last season airing", []step{
			{seasons: []int{done, missing, airing}},
			{seasons: []int{done, missing, airing}},
			{seasons: []int{done, done, airing}},
			{want: []string{all + " (S1, S2)"}},
			{},
			{seasons: []int{done, done, missing}}, // the finale aired, not downloaded yet
			{seasons: []int{done, done, done}},
			{want: []string{all}},
			{},
		}},
		{"last season announced without episodes", []step{
			{seasons: []int{done, done, empty}},
			{want: []string{all + " (S1, S2)"}},
		}},
		{"restart while holding for a download", []step{
			{seasons: []int{done, done, missing}},
			{restart: true},
			{},
			{seasons: []int{done, done, done}},
			{want: []string{all}},
		}},
		{"restart while a season airs", []step{
			{seasons: []int{done, done, airing}},
			{restart: true, want: []string{all + " (S1, S2)"}},
			{restart: true},
		}},
		{"single season", []step{
			{seasons: []int{airing}},
			{seasons: []int{done}},
			{want: []string{all}},
			{},
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			t.Parallel()
			e := newEnv(t, false)
			_, admin, _ := setupUsers(t, e)
			sonarr := newFakeArr(t, "sonarr")
			addInstance(t, e, admin, "sonarr", sonarr)
			ctx := context.Background()
			pushes := &pushLog{}
			e.notifier.SetPusher(pushes)
			var webhooks atomic.Int32
			recv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { webhooks.Add(1) }))
			defer recv.Close()
			call(t, e.app, "POST", "/api/v1/admin/webhooks", `{"name":"w","url":"`+recv.URL+`","events":["media.available"],"enabled":true}`, admin)

			now := time.Date(2026, 10, 11, 12, 0, 0, 0, time.UTC)
			refresh := &refreshCounter{}
			setup := func(s *requests.Service) *requests.Service {
				s.SetClock(func() time.Time { return now })
				s.SetAlertHold(time.Minute, 3*time.Minute)
				s.SetLibrary(refresh)
				s.SetFollowUpDelays()
				return s
			}
			svc := setup(e.reqs)

			n := len(c.steps[0].seasons)
			req := &store.Request{ID: store.NewID(), MediaType: "tv", TMDBID: 2, Title: all, RequestedBy: "bob",
				Status: store.StatusApproved, SentAt: 1, ServarrID: 77}
			inst, err := e.st.DefaultServarr(ctx, "sonarr")
			if err != nil {
				t.Fatal(err)
			}
			req.InstanceID = inst.ID
			var wanted []int
			for i := range n {
				wanted = append(wanted, i+1)
			}
			if err := e.st.CreateRequest(ctx, req, wanted); err != nil {
				t.Fatal(err)
			}

			finished := map[int]bool{}
			var sent []string
			for i, st := range c.steps {
				if st.seasons != nil {
					var parts []string
					files, count := 0, 0
					for j, state := range st.seasons {
						stats := map[int]string{
							missing: `"episodeFileCount":0,"episodeCount":8,"totalEpisodeCount":8`,
							done:    `"episodeFileCount":8,"episodeCount":8,"totalEpisodeCount":8`,
							airing:  `"episodeFileCount":3,"episodeCount":3,"totalEpisodeCount":8,"nextAiring":"2026-11-27T05:00:00Z"`,
							empty:   `"episodeFileCount":0,"episodeCount":0,"totalEpisodeCount":0`,
						}[state]
						f, c := map[int]int{done: 8, airing: 3}[state], map[int]int{missing: 8, done: 8, airing: 3}[state]
						files, count = files+f, count+c
						parts = append(parts, fmt.Sprintf(`{"seasonNumber":%d,"monitored":true,"statistics":{%s}}`, j+1, stats))
					}
					sonarr.series77.Store(fmt.Sprintf(`{"id":77,"tvdbId":81189,"monitored":true,"statistics":{"episodeFileCount":%d,"episodeCount":%d},"seasons":[%s]}`,
						files, count, strings.Join(parts, ",")))
				}
				if st.restart {
					svc = setup(requests.New(e.st, nil, e.hub, e.notifier, false))
				}
				before, fresh := refresh.n.Load(), false
				for j, state := range st.seasons {
					fresh = fresh || state == done && !finished[j]
					finished[j] = state == done
				}
				for range 2 {
					if _, err := svc.Poll(ctx); err != nil {
						t.Fatal(err)
					}
				}
				if fresh && refresh.n.Load() == before {
					t.Fatalf("step %d: a finished season did not refresh the library", i)
				}
				sent = append(sent, st.want...)
				pushes.mu.Lock()
				got := slices.Clone(pushes.subjects)
				pushes.mu.Unlock()
				if !slices.Equal(got, sent) {
					t.Fatalf("step %d: pushes = %q, want %q", i, got, sent)
				}
				now = now.Add(4 * time.Minute)
			}
			finals := int32(0)
			if sent[len(sent)-1] == all {
				finals = 1
				waitFor(t, "webhook", func() bool { return webhooks.Load() == 1 })
			}
			time.Sleep(50 * time.Millisecond)
			if got := webhooks.Load(); got != finals {
				t.Fatalf("media.available sent %d times, want %d", got, finals)
			}
		})
	}
}

// The final alert is not sent when every season was already announced (rows from an older version).
func TestFinalAlertSkippedWhenSeasonsAnnounced(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	ctx := context.Background()
	pushes := &pushLog{}
	e.notifier.SetPusher(pushes)
	req := &store.Request{ID: store.NewID(), MediaType: "tv", TMDBID: 2, Title: "Show Two", RequestedBy: "bob", Status: store.StatusAvailable, AvailableAt: 1}
	if err := e.st.CreateRequest(ctx, req, []int{1, 2}); err != nil {
		t.Fatal(err)
	}
	if err := e.st.MarkSeasonsAlerted(ctx, req.ID, []int{1, 2}, 1); err != nil {
		t.Fatal(err)
	}
	if err := e.reqs.SendDueAlerts(ctx); err != nil {
		t.Fatal(err)
	}
	if r, _ := e.st.GetRequest(ctx, req.ID); r.NotifiedAt == 0 || len(pushes.subjects) != 0 {
		t.Fatalf("notified at %d, pushes = %q", r.NotifiedAt, pushes.subjects)
	}
}

// A pending request whose title shows up in the library anyway (added outside Tipsarr) turns available
// on the next poll, and the requester gets the "now available" alert once (issue #44).
func TestPendingRequestClosedWhenInLibrary(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, admin, bob := setupUsers(t, e)
	addInstance(t, e, admin, "radarr", newFakeArr(t, "radarr"))
	ctx := context.Background()

	var n atomic.Int32
	recv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { n.Add(1) }))
	defer recv.Close()
	call(t, e.app, "POST", "/api/v1/admin/webhooks", `{"name":"w","url":"`+recv.URL+`","events":["media.available"],"enabled":true}`, admin)

	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, bob)
	movie := decodeReq(t, body)
	if movie.Status != "pending" {
		t.Fatalf("movie = %s", body)
	}
	e.reqs.Poll(ctx)
	if _, b := call(t, e.app, "GET", "/api/v1/requests/"+movie.ID, "", bob); decodeReq(t, b).Status != "pending" {
		t.Fatalf("closed before the library had it: %s", b)
	}

	if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}, nil); err != nil {
		t.Fatal(err)
	}
	e.reqs.Poll(ctx)
	if _, b := call(t, e.app, "GET", "/api/v1/requests/"+movie.ID, "", bob); decodeReq(t, b).Status != "available" {
		t.Fatalf("not available after the library had it: %s", b)
	}
	waitFor(t, "available alert", func() bool { return n.Load() == 1 })
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if got := n.Load(); got != 1 {
		t.Fatalf("alert sent %d times", got)
	}
}

// Show requests close only when the library holds every episode of every requested season, and a
// request sent to Sonarr is left to the Sonarr poll (issue #44).
func TestShowRequestClosedOnlyWhenSeasonsComplete(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	setup := func(t *testing.T) (*env, *http.Cookie, *http.Cookie, func(int), func(string) string) {
		e := newEnv(t, false)
		_, admin, bob := setupUsers(t, e)
		addInstance(t, e, admin, "sonarr", newFakeArr(t, "sonarr"))
		library := func(episodes int) {
			t.Helper()
			if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "tv", TMDBID: 2, JellyfinID: "j2", Title: "Show Two"}},
				[]store.LibrarySeason{{TMDBID: 2, SeasonNumber: 1, EpisodeCount: episodes}, {TMDBID: 2, SeasonNumber: 2, EpisodeCount: episodes}}); err != nil {
				t.Fatal(err)
			}
		}
		status := func(id string) string {
			r, err := e.st.GetRequest(ctx, id)
			if err != nil {
				t.Fatal(err)
			}
			return r.Status
		}
		return e, admin, bob, library, status
	}

	t.Run("in flight", func(t *testing.T) {
		e, admin, _, library, status := setup(t)
		_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[2]}`, admin)
		sent := decodeReq(t, body)
		if r, _ := e.st.GetRequest(ctx, sent.ID); r.Status != store.StatusApproved || r.SentAt == 0 {
			t.Fatalf("admin request = %+v", r)
		}
		library(1) // Sonarr imported E01 only
		e.reqs.Poll(ctx)
		library(10)
		e.reqs.Poll(ctx)
		if s := status(sent.ID); s != store.StatusApproved {
			t.Fatalf("in-flight request closed by the library instead of Sonarr: %s", s)
		}
	})

	t.Run("pending", func(t *testing.T) {
		e, _, bob, library, status := setup(t)
		_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[1]}`, bob)
		pending := decodeReq(t, body)
		library(1)
		e.reqs.Poll(ctx)
		if s := status(pending.ID); s != store.StatusPending {
			t.Fatalf("pending request closed on a partial season: %s", s)
		}
		library(10)
		e.reqs.Poll(ctx)
		if s := status(pending.ID); s != store.StatusAvailable {
			t.Fatalf("pending request not closed with complete seasons: %s", s)
		}
	})
}

// An approval that is still waiting for Radarr when the library closes the request does not overwrite
// the close: the request stays available and the requester is told once (issue #44).
func TestApproveLosesToLibraryClose(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, admin, bob := setupUsers(t, e)
	arr := newFakeArr(t, "radarr")
	addInstance(t, e, admin, "radarr", arr)
	ctx := context.Background()

	var n atomic.Int32
	recv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { n.Add(1) }))
	defer recv.Close()
	call(t, e.app, "POST", "/api/v1/admin/webhooks", `{"name":"w","url":"`+recv.URL+`","events":["media.available"],"enabled":true}`, admin)

	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, bob)
	req := decodeReq(t, body)
	e.reqs.Poll(ctx) // the library generation is now seen
	arr.beforeAdd.Store(func() {
		if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}, nil); err != nil {
			t.Error(err)
		}
		e.reqs.Poll(ctx)
	})
	if resp, b := call(t, e.app, "POST", "/api/v1/requests/"+req.ID+"/approve", `{}`, admin); resp.StatusCode != http.StatusConflict {
		t.Fatalf("approve = %d %s", resp.StatusCode, b)
	}
	r, err := e.st.GetRequest(ctx, req.ID)
	if err != nil {
		t.Fatal(err)
	}
	if r.Status != store.StatusAvailable || r.NotifiedAt == 0 {
		t.Fatalf("request after the race = %+v", r)
	}
	waitFor(t, "available alert", func() bool { return n.Load() == 1 })
	arr.hasFile.Store(true)
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if got := n.Load(); got != 1 {
		t.Fatalf("alert sent %d times", got)
	}
}

// In dry-run an approved request is never sent, so the library closes it like a pending one.
func TestDryRunApprovedClosedWhenInLibrary(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, _ := setupUsers(t, e)
	addInstance(t, e, admin, "radarr", newFakeArr(t, "radarr"))
	ctx := context.Background()

	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, admin)
	req := decodeReq(t, body)
	if r, _ := e.st.GetRequest(ctx, req.ID); r.Status != store.StatusApproved || r.SentAt != 0 {
		t.Fatalf("dry-run admin request = %+v", r)
	}
	if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}, nil); err != nil {
		t.Fatal(err)
	}
	e.reqs.Poll(ctx)
	if r, _ := e.st.GetRequest(ctx, req.ID); r.Status != store.StatusAvailable {
		t.Fatalf("dry-run approved request not closed: %+v", r)
	}
}

// A season still airing (issue #50): Sonarr's episodeCount only counts the aired episodes, so the
// request stays open with the real count until the whole season is on disk, undated episodes included,
// and the "now available" alert waits until the library holds the last episode.
func TestAiringSeasonStaysOpen(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, admin, _ := setupUsers(t, e)
	sonarr := newFakeArr(t, "sonarr")
	addInstance(t, e, admin, "sonarr", sonarr)
	ctx := context.Background()

	var alerts atomic.Int32
	recv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { alerts.Add(1) }))
	defer recv.Close()
	call(t, e.app, "POST", "/api/v1/admin/webhooks", `{"name":"w","url":"`+recv.URL+`","events":["media.available"],"enabled":true}`, admin)

	series := func(files, count int, nextAiring string) string {
		na := ""
		if nextAiring != "" {
			na = `,"nextAiring":"` + nextAiring + `"`
		}
		return fmt.Sprintf(`{"id":77,"tvdbId":81189,"monitored":true,"statistics":{"episodeFileCount":%d,"episodeCount":%d},`+
			`"seasons":[{"seasonNumber":1,"monitored":true,"statistics":{"episodeFileCount":%d,"episodeCount":%d,"totalEpisodeCount":8%s}}]}`,
			files, count, files, count, na)
	}
	episodes := func(withFile int, undatedMonitored bool) string {
		var eps []string
		for i := 1; i <= 8; i++ {
			switch {
			case i <= withFile:
				eps = append(eps, fmt.Sprintf(`{"id":%d,"seasonNumber":1,"episodeNumber":%d,"airDate":"2026-11-0%d","monitored":true,"hasFile":true}`, i, i, i))
			default:
				eps = append(eps, fmt.Sprintf(`{"id":%d,"seasonNumber":1,"episodeNumber":%d,"monitored":%t,"hasFile":false}`, i, i, undatedMonitored))
			}
		}
		return "[" + strings.Join(eps, ",") + "]"
	}
	library := func(n int) {
		t.Helper()
		if err := e.st.ReplaceLibrary(ctx, []store.LibraryItem{{MediaType: "tv", TMDBID: 2, JellyfinID: "j2", Title: "Show Two"}},
			[]store.LibrarySeason{{TMDBID: 2, SeasonNumber: 1, EpisodeCount: n}}); err != nil {
			t.Fatal(err)
		}
	}
	type seasonProgress struct {
		Season, Percent, Episodes, Total int
		Airing                           bool
	}
	view := func(id string) (string, string, []seasonProgress) {
		t.Helper()
		_, b := call(t, e.app, "GET", "/api/v1/requests/"+id, "", admin)
		var v struct {
			Status, Stage  string
			SeasonProgress []seasonProgress
		}
		if err := json.Unmarshal([]byte(b), &v); err != nil {
			t.Fatal(err)
		}
		return v.Status, v.Stage, v.SeasonProgress
	}

	sonarr.series77.Store(series(3, 3, "2026-11-27T05:00:00Z"))
	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[1]}`, admin)
	req := decodeReq(t, body)
	if req.Status != "approved" {
		t.Fatalf("request = %s", body)
	}
	// Sonarr tracks it now: the detail sizes season 1 with its 8 episodes
	sonarr.seriesJSON.Store(`[{"id":77,"tvdbId":81189,"monitored":true,"seasons":[{"seasonNumber":1,"monitored":true,"statistics":{"totalEpisodeCount":8}}]}]`)
	library(3)

	// 3 aired, 3 on disk, 5 to air
	e.reqs.Poll(ctx)
	if st, stage, sp := view(req.ID); st != "approved" || stage != "searching" || len(sp) != 1 || sp[0] != (seasonProgress{1, 37, 3, 8, true}) {
		t.Fatalf("airing season = %s %s %+v", st, stage, sp)
	}

	// the 5 others have no air date yet: Sonarr's statistics forget them, the episode list does not
	sonarr.series77.Store(series(3, 3, ""))
	sonarr.episodeJSON.Store(episodes(3, true))
	e.reqs.Poll(ctx)
	if st, _, sp := view(req.ID); st != "approved" || len(sp) != 1 || sp[0] != (seasonProgress{1, 37, 3, 8, true}) {
		t.Fatalf("season with undated episodes = %s %+v", st, sp)
	}

	// every episode on disk: available, but the alert waits until the library has the last one
	sonarr.series77.Store(series(8, 8, ""))
	sonarr.episodeJSON.Store(episodes(8, true))
	e.reqs.Poll(ctx)
	if st, _, _ := view(req.ID); st != "available" {
		t.Fatalf("finished season not available: %s", st)
	}
	e.reqs.Poll(ctx)
	time.Sleep(100 * time.Millisecond)
	if n := alerts.Load(); n != 0 {
		t.Fatalf("alert sent while the library had 3 of 8 episodes (%d)", n)
	}
	library(8)
	e.reqs.Poll(ctx)
	waitFor(t, "alert once the library has the season", func() bool { return alerts.Load() == 1 })
}
