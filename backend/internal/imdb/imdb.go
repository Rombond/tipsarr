// Package imdb imports IMDb ratings for shows and episodes from the IMDb non-commercial datasets
// (https://datasets.imdbws.com: title.ratings.tsv.gz and title.episode.tsv.gz). The licence allows
// personal, non-commercial use only and the datasets may not be redistributed: each server
// downloads the daily files itself, keeps only the ratings of the shows Tipsarr cares about (the
// ones in its library, requested or watchlisted), and nothing else ever leaves this server.
//
// There is no call to IMDb at request time: the imdb-ratings job refreshes the local copy, and a
// failed job keeps the last imported data. Episodes are only rated when the season numbers TMDB
// and IMDb agree — see SeasonScores.
package imdb

import (
	"bufio"
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/i18n"
	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

const defaultBaseURL = "https://datasets.imdbws.com/"

const (
	fileRatings  = "title.ratings.tsv.gz" // tconst, averageRating, numVotes
	fileEpisodes = "title.episode.tsv.gz" // tconst, parentTconst, seasonNumber, episodeNumber
)

// How long a TMDB → IMDb mapping is trusted before it is resolved again. A show TMDB has no IMDb
// id for is retried sooner: the id may appear later.
const (
	resolveTTL   = 7 * 24 * time.Hour
	retryNoIDAge = 24 * time.Hour
)

// The settings holding the last ETag of each dataset, so an unchanged file costs one small
// request instead of a 50 MB download.
const (
	settingETagRatings  = "imdb.etag.ratings"
	settingETagEpisodes = "imdb.etag.episodes"
)

// Score is an IMDb rating: the average out of 10 and the number of votes.
type Score struct {
	Value float64
	Votes int64
}

type Service struct {
	store   *store.Store
	media   *media.Service
	baseURL string // dataset base URL (tests and the demo point it at a fake)
	http    *http.Client
}

func New(s *store.Store, m *media.Service, baseURL string) *Service {
	if baseURL == "" {
		baseURL = defaultBaseURL
	}
	return &Service{store: s, media: m, baseURL: strings.TrimRight(baseURL, "/") + "/", http: &http.Client{Timeout: 10 * time.Minute}}
}

// Refresh downloads the IMDb datasets and imports the ratings of the shows Tipsarr cares about.
// It is the imdb-ratings job (daily) and never contacts Jellyfin.
func (s *Service) Refresh(ctx context.Context) (i18n.Msg, error) {
	ids, err := s.store.ShowTMDBIDs(ctx)
	if err != nil {
		return i18n.Msg{}, err
	}
	if len(ids) == 0 {
		return i18n.M("srv.job.imdb.no_shows"), jobs.ErrSkipped
	}

	tconsts, newlyMapped, err := s.resolveShows(ctx, ids)
	if err != nil {
		if errors.Is(err, media.ErrNotConfigured) {
			return i18n.M("srv.job.skip.no_tmdb_key"), jobs.ErrSkipped
		}
		return i18n.Msg{}, err
	}
	if len(tconsts) == 0 {
		return i18n.M("srv.job.imdb.no_ids"), jobs.ErrSkipped
	}
	series := make(map[string]bool, len(tconsts))
	for _, tc := range tconsts {
		series[tc] = true
	}

	// The episodes file. A show mapped for the first time forces the download even when IMDb says
	// the file did not change: its episodes are not in the stored copy yet.
	epBody, epETag, epChanged, err := s.fetchDataset(ctx, fileEpisodes, settingETagEpisodes, newlyMapped)
	if err != nil {
		return i18n.Msg{}, err
	}
	if epBody != nil {
		defer epBody.Close()
	}
	var episodes []store.IMDBEpisode
	if epChanged {
		eps, err := parseEpisodes(ctx, epBody, series)
		if err != nil {
			return i18n.Msg{}, err
		}
		episodes = eps
	} else {
		kept, err := s.store.AllIMDBEpisodes(ctx)
		if err != nil {
			return i18n.Msg{}, err
		}
		episodes = kept
	}

	// The ratings file: the series and the episodes of the shows above.
	ratingSet := make(map[string]bool, len(tconsts)+len(episodes))
	for _, tc := range tconsts {
		ratingSet[tc] = true
	}
	for _, ep := range episodes {
		ratingSet[ep.TConst] = true
	}
	rtBody, rtETag, rtChanged, err := s.fetchDataset(ctx, fileRatings, settingETagRatings, newlyMapped || epChanged)
	if err != nil {
		return i18n.Msg{}, err
	}
	if rtBody != nil {
		defer rtBody.Close()
	}
	var ratings []store.IMDBRating
	if rtChanged {
		rs, err := parseRatings(ctx, rtBody, ratingSet)
		if err != nil {
			return i18n.Msg{}, err
		}
		ratings = rs
	} else {
		kept, err := s.store.AllIMDBRatings(ctx)
		if err != nil {
			return i18n.Msg{}, err
		}
		for _, row := range kept {
			if ratingSet[row.TConst] {
				ratings = append(ratings, row)
			}
		}
	}

	// Both files unchanged since the last import: the stored copy is already up to date, and
	// rewriting it would do nothing.
	if !epChanged && !rtChanged {
		return i18n.M("srv.job.imdb.uptodate", "shows", len(tconsts)), nil
	}

	if err := s.store.ReplaceIMDBData(ctx, ratings, episodes); err != nil {
		return i18n.Msg{}, err
	}
	// The ETags are saved only once the import is committed: saved earlier, a failed import
	// would leave the next run with 304s over a stale or empty copy.
	if epChanged && epETag != "" {
		_ = s.store.SetSetting(ctx, settingETagEpisodes, epETag)
	}
	if rtChanged && rtETag != "" {
		_ = s.store.SetSetting(ctx, settingETagRatings, rtETag)
	}
	return i18n.M("srv.job.imdb.imported", "shows", len(tconsts), "episodes", len(episodes), "rated", len(ratings)), nil
}

// resolveShows caches the TMDB → IMDb id of each show and returns the IMDb ids of the shows
// Tipsarr knows. newlyMapped tells whether any show was mapped for the first time (or after TMDB
// had no id for it): the datasets must then be read in full, whatever they say.
func (s *Service) resolveShows(ctx context.Context, ids []int64) (tconsts []string, newlyMapped bool, err error) {
	now := time.Now().Unix()
	for _, id := range ids {
		show, ok, err := s.store.GetIMDBShow(ctx, id)
		if err != nil {
			return nil, false, err
		}
		switch {
		case ok && show.TConst != "" && now-show.CheckedAt < int64(resolveTTL.Seconds()):
			tconsts = append(tconsts, show.TConst) // cached mapping still fresh
			continue
		case ok && show.TConst == "" && now-show.CheckedAt < int64(retryNoIDAge.Seconds()):
			continue // checked yesterday: no IMDb id yet, try again tomorrow
		}
		tconst, err := s.media.ShowIMDBID(ctx, int(id))
		switch {
		case errors.Is(err, media.ErrNotConfigured):
			return nil, false, err // the mapping needs TMDB: the whole job gives up
		case errors.Is(err, media.ErrNotFound):
			tconst = "" // TMDB does not know this show (any more)
		case err != nil:
			return nil, false, err
		}
		if err := s.store.SaveIMDBShow(ctx, store.IMDBShow{TMDBID: id, TConst: tconst, CheckedAt: now}); err != nil {
			return nil, false, err
		}
		if tconst != "" {
			tconsts = append(tconsts, tconst)
			if !ok || show.TConst == "" {
				newlyMapped = true
			}
		}
	}
	return tconsts, newlyMapped, nil
}

// fetchDataset does one conditional GET of a dataset. force skips the conditional headers (a newly
// matched show needs the file even when IMDb says it did not change). The body must be closed by
// the caller; it is nil when the file did not change (304).
func (s *Service) fetchDataset(ctx context.Context, name, etagSetting string, force bool) (body io.ReadCloser, etag string, changed bool, err error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.baseURL+name, nil)
	if err != nil {
		return nil, "", false, err
	}
	if !force {
		if saved, err := s.store.GetSetting(ctx, etagSetting); err == nil && saved != "" {
			req.Header.Set("If-None-Match", saved)
		}
	}
	resp, err := s.http.Do(req)
	if err != nil {
		return nil, "", false, err
	}
	switch resp.StatusCode {
	case http.StatusNotModified:
		resp.Body.Close()
		return nil, "", false, nil
	case http.StatusOK:
		etag = resp.Header.Get("ETag")
		if etag == "" {
			etag = resp.Header.Get("Last-Modified")
		}
		return resp.Body, etag, true, nil
	default:
		resp.Body.Close()
		return nil, "", false, fmt.Errorf("imdb: %s: %s", name, resp.Status)
	}
}

// parseEpisodes streams title.episode.tsv.gz and keeps the rows of the wanted series. The file is
// never loaded whole: only the kept rows stay in memory.
func parseEpisodes(ctx context.Context, r io.Reader, wanted map[string]bool) ([]store.IMDBEpisode, error) {
	gz, err := gzip.NewReader(r)
	if err != nil {
		return nil, err
	}
	defer gz.Close()
	sc := bufio.NewScanner(gz)
	sc.Buffer(make([]byte, 0, 64<<10), 1<<20)
	var out []store.IMDBEpisode
	for sc.Scan() {
		line := sc.Text()
		if line == "" || strings.HasPrefix(line, "tconst") {
			continue // header
		}
		f := strings.Split(line, "\t")
		if len(f) < 4 || !wanted[f[1]] {
			continue
		}
		season, err1 := strconv.Atoi(f[2])
		episode, err2 := strconv.Atoi(f[3])
		if err1 != nil || err2 != nil {
			continue // \N: IMDb does not number this episode
		}
		out = append(out, store.IMDBEpisode{TConst: f[0], Parent: f[1], Season: season, Episode: episode})
	}
	return out, sc.Err()
}

// parseRatings streams title.ratings.tsv.gz and keeps the wanted titles (series and episodes).
func parseRatings(ctx context.Context, r io.Reader, wanted map[string]bool) ([]store.IMDBRating, error) {
	gz, err := gzip.NewReader(r)
	if err != nil {
		return nil, err
	}
	defer gz.Close()
	sc := bufio.NewScanner(gz)
	sc.Buffer(make([]byte, 0, 64<<10), 1<<20)
	var out []store.IMDBRating
	for sc.Scan() {
		line := sc.Text()
		if line == "" || strings.HasPrefix(line, "tconst") {
			continue // header
		}
		f := strings.Split(line, "\t")
		if len(f) < 3 || !wanted[f[0]] {
			continue
		}
		rating, err := strconv.ParseFloat(f[1], 64)
		if err != nil {
			continue
		}
		votes, err := strconv.ParseInt(f[2], 10, 64)
		if err != nil {
			continue
		}
		out = append(out, store.IMDBRating{TConst: f[0], Rating: rating, Votes: votes})
	}
	return out, sc.Err()
}

// ---- reading what was imported -----------------------------------------------------------------

// ShowScore returns the IMDb rating of a show and its IMDb id (for the link). ok=false when the
// show has no IMDb mapping or no rating was imported.
func (s *Service) ShowScore(ctx context.Context, tmdbID int64) (Score, string, bool) {
	show, ok, err := s.store.GetIMDBShow(ctx, tmdbID)
	if err != nil || !ok || show.TConst == "" {
		return Score{}, "", false
	}
	r, ok, err := s.store.IMDBRatingFor(ctx, show.TConst)
	if err != nil || !ok {
		return Score{}, "", false
	}
	return Score{Value: r.Rating, Votes: r.Votes}, show.TConst, true
}

// SeasonScores returns the IMDb ratings of one season of a show, keyed by episode number; the
// season number is the show's TMDB season number, the numbering IMDb's data follows. Episodes
// IMDb has not rated yet are missing from the map.
//
// ok=false when IMDb lists a different number of episodes for the season than the caller shows:
// the numbering cannot be trusted then, and a rating on the wrong episode is worse than none
// (issue #71). The count also covers seasons split differently between TMDB and IMDb.
func (s *Service) SeasonScores(ctx context.Context, tmdbID int64, season, count int) (map[int]Score, bool) {
	show, ok, err := s.store.GetIMDBShow(ctx, tmdbID)
	if err != nil || !ok || show.TConst == "" {
		return nil, false
	}
	rows, err := s.store.IMDBSeasonEpisodes(ctx, show.TConst, season)
	if err != nil || len(rows) != count {
		return nil, false
	}
	out := make(map[int]Score, len(rows))
	for _, r := range rows {
		if r.Rating != nil {
			out[r.Episode] = Score{Value: *r.Rating, Votes: *r.Votes}
		}
	}
	return out, true
}
