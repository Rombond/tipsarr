package requests

import (
	"context"
	"fmt"
	"log/slog"
	"maps"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// LibraryRefresher asks the Jellyfin library sync to run soon (debounced), so a finished download
// shows as available in Tipsarr.
type LibraryRefresher interface{ QueueLibrary() }

// How long an alert waits for the library to show the title, at most. Radarr and Sonarr have the
// file before Jellyfin has scanned it and before Tipsarr's library sync has seen it; the person
// who taps the alert expects the title to be playable.
const (
	titleHold  = 10 * time.Minute // movie or whole show: sent earlier as soon as the library has it
	seasonHold = 3 * time.Minute  // one season of a show: the library cannot tell us, so a short wait
)

// SetLibrary lets the service ask the library sync to refresh when a download finishes.
func (s *Service) SetLibrary(l LibraryRefresher) { s.lib = l }

// SetClock and SetAlertHold are for tests.
func (s *Service) SetClock(now func() time.Time) { s.now = now }
func (s *Service) SetAlertHold(title, season time.Duration) {
	s.titleHold, s.seasonHold = title, season
}

func (s *Service) refreshLibrary() {
	if s.lib != nil {
		s.lib.QueueLibrary()
	}
}

// Jellyfin indexes a new file some time after Radarr or Sonarr report it (its real-time monitor, or a
// scan): a library sync right after the download can miss it, and the next scheduled sync is hours
// away. So a finished download also gets these later refreshes, until the library shows it.
var followUpDelays = []time.Duration{time.Minute, 3 * time.Minute, 10 * time.Minute}

// SetFollowUpDelays is for tests.
func (s *Service) SetFollowUpDelays(d ...time.Duration) {
	s.mu.Lock()
	s.followUpDelays = d
	s.mu.Unlock()
}

// followUpLibrary refreshes the library now, then again after each follow-up delay while the library
// still lacks what finished (the movie, or the given seasons of the show). One schedule per request:
// a later call adds its seasons and starts the schedule again.
func (s *Service) followUpLibrary(r *store.Request, seasons ...int) {
	s.refreshLibrary()
	if s.lib == nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	f := s.followUps[r.ID]
	if f == nil {
		f = &followUp{movie: r.MediaType == "movie", tmdbID: int(r.TMDBID), seasons: map[int]bool{}}
		s.followUps[r.ID] = f
	} else if f.timer != nil {
		f.timer.Stop()
	}
	for _, n := range seasons {
		f.seasons[n] = true
	}
	f.step = 0
	s.scheduleFollowUp(r.ID, f)
}

type followUp struct {
	movie   bool
	tmdbID  int
	seasons map[int]bool // empty for a show: any season in the library is enough
	step    int
	timer   *time.Timer
}

// scheduleFollowUp arms the next refresh of f; s.mu is held.
func (s *Service) scheduleFollowUp(id string, f *followUp) {
	if f.step >= len(s.followUpDelays) {
		delete(s.followUps, id)
		return
	}
	f.timer = time.AfterFunc(s.followUpDelays[f.step], func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		s.mu.Lock()
		if s.followUps[id] != f {
			s.mu.Unlock()
			return
		}
		movie, tmdbID, seasons := f.movie, f.tmdbID, maps.Clone(f.seasons)
		s.mu.Unlock()
		shown := s.libraryShows(ctx, movie, tmdbID, seasons)
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.followUps[id] != f {
			return
		}
		if shown {
			delete(s.followUps, id)
			return
		}
		s.lib.QueueLibrary()
		f.step++
		s.scheduleFollowUp(id, f)
	})
}

// libraryShows reports whether the synced library holds the movie, or the given seasons of the show.
func (s *Service) libraryShows(ctx context.Context, movie bool, tmdbID int, seasons map[int]bool) bool {
	if movie {
		found, err := s.store.LibraryIDs(ctx, "movie", []int{tmdbID})
		return err == nil && found[tmdbID]
	}
	have, err := s.store.LibrarySeasons(ctx, tmdbID)
	if err != nil {
		return false
	}
	if len(seasons) == 0 {
		return len(have) > 0
	}
	for n := range seasons {
		if have[n] == 0 {
			return false
		}
	}
	return true
}

// noteSeasons stamps the requested seasons of a show that are complete, so each can be announced
// before the whole request is. Only requests with more than one season get season alerts.
func (s *Service) noteSeasons(ctx context.Context, r *store.Request, requested []int, progress []SeasonProgress) {
	if len(requested) < 2 {
		return
	}
	want := map[int]bool{}
	for _, n := range requested {
		want[n] = true
	}
	for _, p := range progress {
		if !want[p.Season] || p.Percent < 100 {
			continue
		}
		if first, err := s.store.MarkSeasonDone(ctx, r.ID, p.Season, s.now().Unix()); err == nil && first {
			s.followUpLibrary(r, p.Season)
		}
	}
}

// SendDueAlerts sends the "now available" alerts that were held back: for a finished request once the
// library shows the title (or after titleHold), for a finished season of a show still downloading after
// seasonHold. Each alert is sent once. The poll job runs it on every tick.
func (s *Service) SendDueAlerts(ctx context.Context) error {
	now := s.now().Unix()
	reqs, err := s.store.RequestsAwaitingAlert(ctx)
	if err != nil {
		return err
	}
	for i := range reqs {
		r := &reqs[i]
		if now-r.AvailableAt < int64(s.titleHold.Seconds()) && !s.inLibrary(ctx, r) {
			continue
		}
		skip := false
		if r.MediaType == "tv" {
			rows, err := s.store.RequestSeasonRows(ctx, r.ID)
			if err != nil {
				slog.Warn("alert seasons", "id", r.ID, "err", err)
				continue
			}
			var unannounced []int
			for _, row := range rows {
				if row.NotifiedAt == 0 {
					unannounced = append(unannounced, row.SeasonNumber)
				}
			}
			// every season of a multi-season request was already announced: the last alert would repeat the news
			skip = len(rows) > 1 && len(unannounced) == 0
			if err := s.store.MarkSeasonsAlerted(ctx, r.ID, unannounced, now); err != nil {
				slog.Warn("alert seasons", "id", r.ID, "err", err)
				continue
			}
		}
		if err := s.store.MarkRequestAlerted(ctx, r.ID, now); err != nil {
			slog.Warn("alert mark", "id", r.ID, "err", err)
			continue
		}
		if skip {
			continue
		}
		s.notify.Send(s.event(ctx, notify.MediaAvailable, r, ""))
		s.notify.Push(notify.PushEvent{Name: "request.available", ID: r.ID, Subject: r.Title, Users: []string{r.RequestedBy}})
	}

	seasons, err := s.store.SeasonsAwaitingAlert(ctx)
	if err != nil {
		return err
	}
	for _, sn := range seasons {
		if now-sn.DoneAt < int64(s.seasonHold.Seconds()) {
			continue
		}
		r, err := s.store.GetRequest(ctx, sn.RequestID)
		if err != nil {
			continue
		}
		if err := s.store.MarkSeasonsAlerted(ctx, sn.RequestID, []int{sn.SeasonNumber}, now); err != nil {
			continue
		}
		s.notify.Push(notify.PushEvent{Name: "request.available", ID: r.ID, Subject: fmt.Sprintf("%s (S%d)", r.Title, sn.SeasonNumber), Users: []string{r.RequestedBy}})
	}
	return nil
}

// inLibrary reports whether the synced library already holds what was requested.
func (s *Service) inLibrary(ctx context.Context, r *store.Request) bool {
	if r.MediaType == "movie" {
		found, err := s.store.LibraryIDs(ctx, "movie", []int{int(r.TMDBID)})
		return err == nil && found[int(r.TMDBID)]
	}
	have, err := s.store.LibrarySeasons(ctx, int(r.TMDBID))
	if err != nil {
		return false
	}
	requested, err := s.store.RequestSeasons(ctx, []string{r.ID})
	if err != nil || len(requested[r.ID]) == 0 {
		return len(have) > 0
	}
	for _, n := range requested[r.ID] {
		if have[n] == 0 {
			return false
		}
	}
	if r.SeasonNumbering != media.NumberingTVDB || s.media == nil {
		return true // the library's seasons cannot be sized: showing up is enough
	}
	// A season that was airing was already in the library before its last episodes arrived: wait until
	// the library holds all of them.
	return s.showComplete(ctx, r, requested[r.ID], have)
}

// requestedSeasons lists the seasons a show request asked for (nil for a movie or on error).
func (s *Service) requestedSeasons(ctx context.Context, r *store.Request) []int {
	if r.MediaType != "tv" {
		return nil
	}
	rs, err := s.store.RequestSeasons(ctx, []string{r.ID})
	if err != nil {
		return nil
	}
	return rs[r.ID]
}
