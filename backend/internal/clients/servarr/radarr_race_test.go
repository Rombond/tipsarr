package servarr

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

const raceBody = `{"message":"constraint failed\nUNIQUE constraint failed: MovieMetadata.TmdbId","description":"code = Constraint (19)"}`

// raceRadarr refuses the first `fails` POSTs with body. With addedAfter > 0 the movie is in the
// library once that many POSTs were seen, as if something else had added it.
func raceRadarr(t *testing.T, fails, addedAfter int, body string) (*Client, *int) {
	t.Helper()
	old := addMovieRetryDelays
	addMovieRetryDelays = []time.Duration{time.Millisecond, time.Millisecond, time.Millisecond}
	posts := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost:
			posts++
			if posts <= fails {
				w.WriteHeader(http.StatusConflict)
				_, _ = w.Write([]byte(body))
				return
			}
			_, _ = w.Write([]byte(`{"id":42,"tmdbId":59859}`))
		case strings.HasSuffix(r.URL.Path, "/lookup/tmdb"):
			_, _ = w.Write([]byte(`{"title":"Kick-Ass 2","tmdbId":59859}`))
		case addedAfter > 0 && posts >= addedAfter:
			_, _ = w.Write([]byte(`[{"id":7,"tmdbId":59859}]`))
		default:
			_, _ = w.Write([]byte(`[]`))
		}
	}))
	t.Cleanup(func() { srv.Close(); addMovieRetryDelays = old })
	return New(KindRadarr, srv.URL, "key", false), &posts
}

func TestAddMovieRetriesCollectionRace(t *testing.T) {
	for _, tc := range []struct {
		name              string
		fails, addedAfter int
		body              string
		id, posts         int
		wantErr           bool
	}{
		{"second try works", 1, 0, raceBody, 42, 2, false},
		{"added meanwhile", 9, 1, raceBody, 7, 1, false},
		{"gives up", 9, 0, raceBody, 0, 4, true},
		{"other conflict is not retried", 9, 0, `{"message":"something else"}`, 0, 1, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c, posts := raceRadarr(t, tc.fails, tc.addedAfter, tc.body)
			id, err := c.AddMovie(context.Background(), 59859, 1, "/movies")
			if id != tc.id || *posts != tc.posts || (err != nil) != tc.wantErr {
				t.Fatalf("id=%d posts=%d err=%v", id, *posts, err)
			}
		})
	}
}

func TestAddMovieRetryStopsWithContext(t *testing.T) {
	c, posts := raceRadarr(t, 9, 0, raceBody)
	addMovieRetryDelays = []time.Duration{time.Minute}
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	if _, err := c.AddMovie(ctx, 59859, 1, "/movies"); err == nil || *posts != 1 {
		t.Fatalf("posts=%d err=%v", *posts, err)
	}
}
