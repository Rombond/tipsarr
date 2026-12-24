package requests

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/auth"
	"github.com/Rombond/tipsarr/backend/internal/clients/tvdb"
	"github.com/Rombond/tipsarr/backend/internal/media"
)

// TheTVDB is optional: each host requests their own key (Settings, or TIPSARR_TVDB_API_KEY). With one, it lists
// the episodes of every show it knows, in the numbering Sonarr uses. Without one, or whenever it cannot answer,
// everything works as if it did not exist: Sonarr and TMDB.

const (
	tvdbTimeout = 12 * time.Second
	tvdbTTL     = 24 * time.Hour
	tvdbPause   = 5 * time.Minute // after a failure: pages must not wait for it each time
)

var errTVDBPaused = errors.New("tvdb: paused after a failure")

// SetTVDB wires TheTVDB. envKey is the key used while none is saved in the settings. nil keeps the feature off.
func (s *Service) SetTVDB(c *tvdb.Client, envKey string) { s.tvdb, s.tvdbEnvKey = c, envKey }

// TVDBConfigured says whether there is a key, saved or from the environment.
func (s *Service) TVDBConfigured(ctx context.Context) bool { return s.tvdbKey(ctx) != "" }

// CheckTVDBKey asks TheTVDB whether it accepts a key (tvdb.ErrInvalidKey when not).
func (s *Service) CheckTVDBKey(ctx context.Context, key string) error {
	if s.tvdb == nil {
		return nil
	}
	ctx, cancel := context.WithTimeout(ctx, tvdbTimeout)
	defer cancel()
	err := s.tvdb.CheckKey(ctx, key)
	if err == nil {
		s.tvdbRetry.Store(0)
	}
	return err
}

func (s *Service) tvdbKey(ctx context.Context) string {
	if s.tvdb == nil {
		return ""
	}
	if key, err := s.store.GetSetting(ctx, auth.SettingTVDBKey); err == nil && key != "" {
		return key
	}
	return s.tvdbEnvKey
}

// tvdbCached reads one TheTVDB list through the cache; when TheTVDB fails, the last list it gave is used, however
// old. An empty result means there is nothing to use.
func tvdbCached[T any](ctx context.Context, s *Service, cacheKey string, load func(ctx context.Context, apiKey string) ([]T, error)) []T {
	apiKey := s.tvdbKey(ctx)
	if apiKey == "" {
		return nil
	}
	var list []T
	if body, ok, _ := s.store.GetCache(ctx, cacheKey); ok && json.Unmarshal(body, &list) == nil {
		return list
	}
	list, err := []T(nil), errTVDBPaused
	if time.Now().Unix() >= s.tvdbRetry.Load() {
		tctx, cancel := context.WithTimeout(ctx, tvdbTimeout)
		defer cancel()
		list, err = load(tctx, apiKey)
	}
	if errors.Is(err, tvdb.ErrNotFound) {
		list, err = []T{}, nil // remembered: TheTVDB is not asked again for a day
	}
	if err != nil {
		if !errors.Is(err, errTVDBPaused) && ctx.Err() == nil { // not when the person just left the page
			slog.Warn("tvdb", "key", cacheKey, "err", err)
			s.tvdbRetry.Store(time.Now().Add(tvdbPause).Unix())
		}
		list = nil
		if body, ok, _ := s.store.GetCacheStale(ctx, cacheKey); ok {
			_ = json.Unmarshal(body, &list)
		}
		return list
	}
	if body, err := json.Marshal(list); err == nil {
		_ = s.store.PutCache(ctx, cacheKey, body, tvdbTTL)
	}
	return list
}

// tvdbSeasons is the season list of a show from TheTVDB; same results as SeasonSource.TVDBSeasons.
func (s *Service) tvdbSeasons(ctx context.Context, tvdbID int) ([]media.TVDBSeason, bool, bool) {
	list := tvdbCached(ctx, s, fmt.Sprintf("tvdb:seasons:%d", tvdbID), func(ctx context.Context, key string) ([]tvdb.Season, error) {
		return s.tvdb.Seasons(ctx, key, tvdbID)
	})
	out := make([]media.TVDBSeason, 0, len(list))
	for _, sn := range list {
		out = append(out, media.TVDBSeason{Number: sn.Number, EpisodeCount: sn.Episodes, FirstAired: sn.FirstAired})
	}
	return out, false, len(out) > 0
}

// tvdbSeason lists season sn from TheTVDB, marked with what Sonarr has; nil when TheTVDB cannot list it.
func (s *Service) tvdbSeason(ctx context.Context, o media.Opts, d *media.Detail, sn *media.Season) *media.SeasonDetail {
	if d.TVDBID <= 0 {
		return nil
	}
	eps := tvdbCached(ctx, s, fmt.Sprintf("tvdb:season:%d:%d:%s", d.TVDBID, sn.Number, o.Language), func(ctx context.Context, key string) ([]tvdb.Episode, error) {
		return s.tvdb.SeasonEpisodes(ctx, key, d.TVDBID, sn.Number, o.Language)
	})
	if len(eps) == 0 {
		return nil
	}
	sd := &media.SeasonDetail{Number: sn.Number, Name: sn.Name, AirDate: sn.AirDate, PosterPath: sn.PosterPath, Source: "tvdb", Episodes: make([]media.Episode, 0, len(eps))}
	for _, e := range eps {
		ep := media.Episode{Number: e.Number, Name: e.Name, Overview: e.Overview, AirDate: e.Aired, Runtime: e.Runtime}
		if f := tvdb.ImageFile(e.Image); f != "" {
			ep.StillPath = "/" + f
		}
		sd.Episodes = append(sd.Episodes, ep)
	}
	s.markEpisodes(ctx, d.TVDBID, sd)
	if sn.TMDBNumber > 0 {
		s.addTMDB(ctx, o, d.TMDBID, sn.TMDBNumber, sd)
	}
	return sd
}

// addTMDB completes TheTVDB's episodes with the scores of the matching TMDB season tn, and with its image and
// synopsis where TheTVDB has none. An episode is only matched when both lists have the same length or the same
// air date for it: better nothing than the score of another episode.
func (s *Service) addTMDB(ctx context.Context, o media.Opts, tmdbID, tn int, sd *media.SeasonDetail) {
	tm, err := s.media.Season(ctx, o, tmdbID, tn)
	if err != nil {
		return
	}
	sd.Overview = tm.Overview
	same := len(tm.Episodes) == len(sd.Episodes)
	by := make(map[int]media.Episode, len(tm.Episodes))
	for _, e := range tm.Episodes {
		by[e.Number] = e
	}
	for i := range sd.Episodes {
		ep := &sd.Episodes[i]
		t, ok := by[ep.Number]
		if !ok || (!same && (t.AirDate == "" || t.AirDate != ep.AirDate)) {
			continue
		}
		ep.VoteAverage = t.VoteAverage
		if ep.StillPath == "" {
			ep.StillPath = t.StillPath
		}
		if ep.Overview == "" {
			ep.Overview = t.Overview
		}
	}
	if same {
		s.annotateIMDB(ctx, tmdbID, tn, sd) // IMDb is matched by TMDB's numbers
	}
}
