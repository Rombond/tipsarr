package imdb

import (
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/store/storetest"
)

// fakeIMDB serves the two dataset files with ETags, the way datasets.imdbws.com does: an
// If-None-Match that matches gets a 304, anything else the gzipped file. The content can be
// swapped between runs to test the refresh path.
type fakeIMDB struct {
	mu   sync.Mutex
	eps  string // raw title.episode.tsv.gz content
	rts  string // raw title.ratings.tsv.gz content
	hits int
}

func (f *fakeIMDB) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	eps, rts := f.eps, f.rts
	f.hits++
	f.mu.Unlock()
	var content string
	switch strings.TrimPrefix(r.URL.Path, "/") {
	case "title.episode.tsv.gz":
		content = eps
	case "title.ratings.tsv.gz":
		content = rts
	default:
		w.WriteHeader(http.StatusNotFound)
		return
	}
	etag := fmt.Sprintf(`"%d"`, len(content)) // changes only when the content changes
	if r.Header.Get("If-None-Match") == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("ETag", etag)
	gz := gzip.NewWriter(w)
	_, _ = gz.Write([]byte(content))
	_ = gz.Close()
}

func (f *fakeIMDB) set(t *testing.T, eps, rts string) {
	t.Helper()
	f.mu.Lock()
	f.eps, f.rts = eps, rts
	f.mu.Unlock()
}

// the show the tests know: tmdb 1 -> tt0944545, with three rated episodes in season 1, one
// unrated in season 2, and an unrelated show (tt0000002) that must never be imported.
const epsFixture = `tconst	parentTconst	seasonNumber	episodeNumber
tt0112345	tt0944545	1	1
tt0112346	tt0944545	1	2
tt0112347	tt0944545	1	3
tt0112350	tt0944545	2	1
tt0222222	tt0000002	1	1
`

const rtsFixture = `tconst	averageRating	numVotes
tt0944545	9.2	959000
tt0112345	9.6	25000
tt0112346	9.4	22000
tt0112347	8.9	20000
tt0000001	7.0	100
tt0000002	6.0	50
`

func newTest(t *testing.T) (*Service, *fakeIMDB) {
	t.Helper()
	st := storetest.Open(t)
	ctx := context.Background()
	if err := st.SetSetting(ctx, "tmdb.api_key", "k123"); err != nil {
		t.Fatal(err)
	}
	if _, err := st.DB.NewInsert().Model(&store.LibraryItem{MediaType: "tv", TMDBID: 1, Title: "Test Show"}).Exec(ctx); err != nil {
		t.Fatal(err)
	}
	tmdb := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("api_key") != "k123" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		switch r.URL.Path {
		case "/tv/1/external_ids":
			_, _ = w.Write([]byte(`{"tvdb_id":81189,"imdb_id":"tt0944545"}`))
		case "/tv/2/external_ids":
			_, _ = w.Write([]byte(`{"tvdb_id":71663,"imdb_id":""}`)) // TMDB has no IMDb id for it
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(tmdb.Close)
	datasets := &fakeIMDB{eps: epsFixture, rts: rtsFixture}
	srv := httptest.NewServer(datasets)
	t.Cleanup(srv.Close)
	return New(st, media.New(st, tmdb.URL), srv.URL), datasets
}

func TestRefreshImports(t *testing.T) {
	svc, datasets := newTest(t)
	ctx := context.Background()

	msg, err := svc.Refresh(ctx)
	if err != nil {
		t.Fatalf("Refresh: %v", err)
	}
	if msg.Code != "srv.job.imdb.imported" {
		t.Fatalf("message %q, want imported", msg.Code)
	}

	// the mapping is cached
	show, ok, err := svc.store.GetIMDBShow(ctx, 1)
	if err != nil || !ok || show.TConst != "tt0944545" {
		t.Fatalf("show mapping: %+v ok=%v err=%v", show, ok, err)
	}

	// only the known show's titles are imported: 1 series + 4 episodes (tt0112350 has no rating yet),
	// the unrelated tt0000001/tt0000002 stay out
	ratings, err := svc.store.AllIMDBRatings(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if len(ratings) != 4 {
		t.Fatalf("ratings: %d, want 4", len(ratings))
	}
	eps, err := svc.store.AllIMDBEpisodes(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if len(eps) != 4 {
		t.Fatalf("episodes: %d, want 4", len(eps))
	}

	// the show score and its IMDb link
	sc, tconst, ok := svc.ShowScore(ctx, 1)
	if !ok || sc.Value != 9.2 || sc.Votes != 959000 || tconst != "tt0944545" {
		t.Fatalf("ShowScore: %+v %q ok=%v", sc, tconst, ok)
	}
	if _, _, ok := svc.ShowScore(ctx, 2); ok { // no mapping for tmdb 2
		t.Fatal("ShowScore(2) should be false")
	}

	// season 1: every episode rated
	scores, ok := svc.SeasonScores(ctx, 1, 1, 3)
	if !ok || len(scores) != 3 {
		t.Fatalf("SeasonScores(s1): ok=%v len=%d", ok, len(scores))
	}
	if scores[1].Value != 9.6 || scores[2].Value != 9.4 || scores[3].Value != 8.9 {
		t.Fatalf("SeasonScores(s1) values: %+v", scores)
	}
	// season 2: one episode, not rated yet — present but blank
	scores, ok = svc.SeasonScores(ctx, 1, 2, 1)
	if !ok || len(scores) != 0 {
		t.Fatalf("SeasonScores(s2): ok=%v len=%d", ok, len(scores))
	}
	// a season split differently must stay blank rather than rate the wrong episode
	if _, ok := svc.SeasonScores(ctx, 1, 1, 4); ok {
		t.Fatal("SeasonScores with a mismatched episode count should be false")
	}

	// a second run sees the files unchanged (ETag) and keeps the data
	before := datasets.hits
	msg, err = svc.Refresh(ctx)
	if err != nil || msg.Code != "srv.job.imdb.uptodate" {
		t.Fatalf("second Refresh: code=%q err=%v", msg.Code, err)
	}
	if datasets.hits-before != 2 {
		t.Fatalf("unchanged files should cost 2 small requests, got %d", datasets.hits-before)
	}
	if n, _ := svc.store.AllIMDBEpisodes(ctx); len(n) != 4 {
		t.Fatalf("episodes lost on a no-op run: %d", len(n))
	}

	// the episodes file grows: a fourth episode appears in season 1
	datasets.set(t, epsFixture+"tt0333333\ttt0944545\t1\t4\n", rtsFixture)
	msg, err = svc.Refresh(ctx)
	if err != nil || msg.Code != "srv.job.imdb.imported" {
		t.Fatalf("refresh after change: code=%q err=%v", msg.Code, err)
	}
	scores, ok = svc.SeasonScores(ctx, 1, 1, 4)
	if !ok || len(scores) != 3 { // the new episode has no rating yet
		t.Fatalf("SeasonScores after growth: ok=%v len=%d", ok, len(scores))
	}
	if _, ok := svc.SeasonScores(ctx, 1, 1, 3); ok {
		t.Fatal("the old count should no longer match")
	}
}

func TestRefreshSkips(t *testing.T) {
	st := storetest.Open(t)
	ctx := context.Background()

	// no shows of interest at all
	svc := New(st, nil, "https://example.invalid/")
	msg, err := svc.Refresh(ctx)
	if err == nil || !errors.Is(err, jobs.ErrSkipped) || msg.Code != "srv.job.imdb.no_shows" {
		t.Fatalf("empty library: msg=%q err=%v", msg.Code, err)
	}

	// a show but no TMDB API key: the mapping cannot be built
	if _, err := st.DB.NewInsert().Model(&store.LibraryItem{MediaType: "tv", TMDBID: 1, Title: "Test Show"}).Exec(ctx); err != nil {
		t.Fatal(err)
	}
	// the media service never reaches the network: fetch gives up on the missing key first
	svc = New(st, media.New(st, "http://127.0.0.1:1"), "https://example.invalid/")
	msg, err = svc.Refresh(ctx)
	if err == nil || !errors.Is(err, jobs.ErrSkipped) || msg.Code != "srv.job.skip.no_tmdb_key" {
		t.Fatalf("no TMDB key: msg=%q err=%v", msg.Code, err)
	}
}

func TestRefreshNoIDs(t *testing.T) {
	st := storetest.Open(t)
	ctx := context.Background()
	if err := st.SetSetting(ctx, "tmdb.api_key", "k123"); err != nil {
		t.Fatal(err)
	}
	if _, err := st.DB.NewInsert().Model(&store.LibraryItem{MediaType: "tv", TMDBID: 2, Title: "No IMDb id"}).Exec(ctx); err != nil {
		t.Fatal(err)
	}
	tmdb := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("api_key") != "k123" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if r.URL.Path == "/tv/2/external_ids" {
			_, _ = w.Write([]byte(`{"tvdb_id":71663,"imdb_id":""}`))
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(tmdb.Close)
	svc := New(st, media.New(st, tmdb.URL), "https://example.invalid/")
	msg, err := svc.Refresh(ctx)
	if err == nil || !errors.Is(err, jobs.ErrSkipped) || msg.Code != "srv.job.imdb.no_ids" {
		t.Fatalf("show without an IMDb id: msg=%q err=%v", msg.Code, err)
	}
	// the empty mapping is stored, so the next run does not ask TMDB again right away
	show, ok, _ := svc.store.GetIMDBShow(ctx, 2)
	if !ok || show.TConst != "" {
		t.Fatalf("empty mapping not stored: %+v ok=%v", show, ok)
	}
}
