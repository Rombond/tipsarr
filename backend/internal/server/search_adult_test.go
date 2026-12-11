package server_test

import (
	"encoding/json"
	"fmt"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/perms"
)

// Titles flagged adult on TMDB are searched only when asked for and allowed (#93).
func TestSearchAdult(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	search := func(q string) media.SearchResult {
		t.Helper()
		resp, body := call(t, e.app, "GET", "/api/v1/search?q="+q, "", bob)
		if resp.StatusCode != 200 {
			t.Fatalf("search %s = %d %s", q, resp.StatusCode, body)
		}
		var sr media.SearchResult
		if err := json.Unmarshal([]byte(body), &sr); err != nil {
			t.Fatal(err)
		}
		return sr
	}
	adult := func(sr media.SearchResult) bool {
		return len(sr.Items) == 1 && sr.Items[0].TMDBID == 290953 && sr.Items[0].Adult
	}

	if sr := search("dagger"); adult(sr) {
		t.Fatalf("default search returned an adult title: %+v", sr)
	}
	// asked for but not allowed: ignored
	if sr := search("dagger&adult=true"); adult(sr) {
		t.Fatalf("adult=true without the permission: %+v", sr)
	}

	call(t, e.app, "PATCH", "/api/v1/admin/users/"+userID(t, e, bob), fmt.Sprintf(`{"permissions":%d}`, perms.SearchAdult), admin)
	if sr := search("dagger"); adult(sr) {
		t.Fatalf("allowed but not asked for: %+v", sr)
	}
	if sr := search("dagger&adult=true"); !adult(sr) {
		t.Fatalf("allowed and asked for: %+v", sr)
	}
}
