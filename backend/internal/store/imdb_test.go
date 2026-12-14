package store

import (
	"context"
	"path/filepath"
	"slices"
	"testing"
)

// ShowTMDBIDs reads requested and watchlisted shows with SELECT DISTINCT: a quoted column
// name there returned the string "DISTINCT tmdb_id" and failed the IMDb job.
func TestShowTMDBIDs(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, "sqlite:"+filepath.Join(t.TempDir(), "imdb.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.UpsertUser(ctx, "u1", "carol", AdminGrant{}); err != nil {
		t.Fatal(err)
	}
	for _, r := range []*Request{
		{ID: "r1", MediaType: "tv", TMDBID: 11, Title: "A", RequestedBy: "u1", Status: StatusPending},
		{ID: "r2", MediaType: "tv", TMDBID: 11, Title: "A", RequestedBy: "u1", Status: StatusPending},
		{ID: "r3", MediaType: "movie", TMDBID: 99, Title: "M", RequestedBy: "u1", Status: StatusPending},
	} {
		if err := s.CreateRequest(ctx, r, nil); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.AddMark(ctx, &UserMark{UserID: "u1", Kind: MarkWatchlist, MediaType: "tv", TMDBID: 22, Title: "B"}); err != nil {
		t.Fatal(err)
	}
	got, err := s.ShowTMDBIDs(ctx)
	if err != nil {
		t.Fatal(err)
	}
	slices.Sort(got)
	if !slices.Equal(got, []int64{11, 22}) {
		t.Fatalf("ids = %v, want [11 22]", got)
	}
}
