package requests

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/store/storetest"
)

// lateLibrary is a library sync that only finds the title from its showAt-th run on: Jellyfin had not
// indexed the file yet when the first syncs ran.
type lateLibrary struct {
	mu      sync.Mutex
	st      *store.Store
	runs    int
	showAt  int
	items   []store.LibraryItem
	seasons []store.LibrarySeason
}

func (l *lateLibrary) QueueLibrary() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.runs++
	if l.runs >= l.showAt {
		_ = l.st.ReplaceLibrary(context.Background(), l.items, l.seasons)
	}
}

func (l *lateLibrary) count() int { l.mu.Lock(); defer l.mu.Unlock(); return l.runs }

// A sync right after the download can run before Jellyfin has the file (issue #72): the follow-up
// refreshes must keep going until the library shows the movie, or the finished season, then stop.
func TestLibraryFollowUpAfterDownload(t *testing.T) {
	t.Parallel()
	cases := []struct {
		name    string
		req     store.Request
		seasons []int
		items   []store.LibraryItem
		lsea    []store.LibrarySeason
	}{
		{name: "movie", req: store.Request{ID: "m", MediaType: "movie", TMDBID: 5},
			items: []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}},
		{name: "season", req: store.Request{ID: "s", MediaType: "tv", TMDBID: 7}, seasons: []int{2},
			items: []store.LibraryItem{{MediaType: "tv", TMDBID: 7, JellyfinID: "j7", Title: "S"}},
			lsea:  []store.LibrarySeason{{TMDBID: 7, SeasonNumber: 1, EpisodeCount: 8}, {TMDBID: 7, SeasonNumber: 2, EpisodeCount: 8}}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			t.Parallel()
			st := storetest.Open(t)
			ctx := context.Background()
			if c.name == "season" { // season 1 is already there: only season 2 counts
				if err := st.ReplaceLibrary(ctx, c.items, c.lsea[:1]); err != nil {
					t.Fatal(err)
				}
			}
			s := New(st, nil, nil, nil, true)
			lib := &lateLibrary{st: st, showAt: 3, items: c.items, seasons: c.lsea}
			s.SetLibrary(lib)
			s.SetFollowUpDelays(5*time.Millisecond, 5*time.Millisecond, 5*time.Millisecond, 5*time.Millisecond, 5*time.Millisecond)

			s.followUpLibrary(&c.req, c.seasons...)
			if lib.count() != 1 {
				t.Fatalf("refreshes right after the download = %d, want 1", lib.count())
			}
			want := map[int]bool{}
			for _, n := range c.seasons {
				want[n] = true
			}
			deadline := time.Now().Add(5 * time.Second)
			for {
				s.mu.Lock()
				pending := len(s.followUps)
				s.mu.Unlock()
				if pending == 0 {
					break
				}
				if time.Now().After(deadline) {
					t.Fatalf("follow-up still pending after %d refreshes", lib.count())
				}
				time.Sleep(2 * time.Millisecond)
			}
			if !s.libraryShows(ctx, c.req.MediaType == "movie", int(c.req.TMDBID), want) {
				t.Fatal("library does not show the title after the follow-ups")
			}
			// shown on the 3rd sync: the follow-ups stop there instead of running all 5 delays
			time.Sleep(30 * time.Millisecond)
			if n := lib.count(); n != 3 {
				t.Fatalf("refreshes = %d, want 3 (stop once the library shows it)", n)
			}
		})
	}
}
