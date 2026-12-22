package server_test

import (
	"context"
	"testing"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// However a request stops waiting for a decision, the managers' phones are told to drop its "New request"
// alert, once, the phone of the person who decided included.
func TestHandledRequestWithdrawsItsAlert(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	_, admin, bob := setupUsers(t, e)
	addInstance(t, e, admin, "radarr", newFakeArr(t, "radarr"))
	relay := newFakeRelay(t)
	call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushRelayUrl":"`+relay.srv.URL+`","pushRelayKey":"pr_relaykey","pushEnabled":true}`, admin)
	phone := appLogin(t, e.app.URL, "alice", "secret", "Alice's iPhone")
	if resp, body := bearerCall(t, e.app.URL, "PUT", "/api/v1/me/devices/current", `{"pushToken":"`+iosTok+`"}`, phone); resp.StatusCode != 200 {
		t.Fatalf("register = %d %s", resp.StatusCode, body)
	}
	create := func(tmdb string) string {
		t.Helper()
		_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":`+tmdb+`}`, bob)
		return decodeReq(t, body).ID
	}
	want := 0
	withdrawn := func(how, id string) {
		t.Helper()
		want++
		waitFor(t, how+": alert withdrawn", func() bool { return len(relay.silent()) >= want })
		time.Sleep(50 * time.Millisecond)
		got := relay.silent()
		if len(got) != want || got[want-1].ID != id || got[want-1].Event != "request.created" || got[want-1].Token != iosTok {
			t.Fatalf("%s: %+v", how, got)
		}
	}

	id := create("5")
	call(t, e.app, "POST", "/api/v1/requests/"+id+"/decline", `{"reason":"no"}`, admin)
	withdrawn("declined", id)
	call(t, e.app, "DELETE", "/api/v1/requests/"+id, "", admin) // no longer pending: nothing to withdraw

	id = create("5")
	call(t, e.app, "DELETE", "/api/v1/requests/"+id, "", bob)
	withdrawn("deleted by the requester", id)

	id = create("5")
	if err := e.st.ReplaceLibrary(context.Background(), []store.LibraryItem{{MediaType: "movie", TMDBID: 5, JellyfinID: "j5", Title: "M"}}, nil); err != nil {
		t.Fatal(err)
	}
	if err := e.reqs.CloseFulfilled(context.Background()); err != nil {
		t.Fatal(err)
	}
	withdrawn("closed by the library", id)

	if err := e.st.ReplaceLibrary(context.Background(), nil, nil); err != nil {
		t.Fatal(err)
	}
	call(t, e.app, "DELETE", "/api/v1/requests/"+id, "", admin)
	id = create("5")
	call(t, e.app, "POST", "/api/v1/requests/"+id+"/approve", `{}`, admin)
	withdrawn("approved", id)
	call(t, e.app, "DELETE", "/api/v1/requests/"+id, "", admin)

	grantPermissions(t, e, admin, bob, perms.Default|perms.AutoApproveMovie)
	id = create("5")
	withdrawn("auto-approved", id)
}
