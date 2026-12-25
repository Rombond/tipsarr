package store

import (
	"context"
	"fmt"
	"testing"
)

// A regeneration landing between the two reads of SuggestionRows must not give rows without their titles.
func TestSuggestionRowsDuringReplace(t *testing.T) {
	ctx := context.Background()
	s, err := Open(ctx, "sqlite:"+t.TempDir()+"/t.db")
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	replace := func(n int) error {
		id := fmt.Sprintf("row%d", n)
		return s.ReplaceSuggestions(ctx, "u", []SuggestionRow{{ID: id, UserID: "u"}}, []SuggestionItem{{RowID: id, MediaType: "tv", TMDBID: 1, Title: "x"}})
	}
	if err := replace(0); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() {
		for n := 1; n <= 400; n++ {
			if err := replace(n); err != nil {
				done <- err
				return
			}
		}
		done <- nil
	}()
	for reads := 0; ; reads++ {
		select {
		case err := <-done:
			if err != nil {
				t.Fatal(err)
			}
			return
		default:
		}
		rows, items, err := s.SuggestionRows(ctx, "u")
		if err != nil {
			t.Fatal(err)
		}
		if len(rows) != 1 || len(items[rows[0].ID]) != 1 {
			t.Fatalf("read %d: %d rows, items %v", reads, len(rows), items)
		}
	}
}
