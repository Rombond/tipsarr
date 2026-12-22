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

}

// A request approved as it is made needs no decision: managers get no "New request" alert, and nothing to
// withdraw. One that could not be approved (no Sonarr here) waits for them like any other.
func TestAutoApprovedRequestSendsNoNewRequestAlert(t *testing.T) {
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
	grantPermissions(t, e, admin, bob, perms.Default|perms.AutoApproveMovie|perms.AutoApproveTV)

	_, body := call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, bob)
	if r := decodeReq(t, body); r.Status != store.StatusApproved {
		t.Fatalf("movie = %s", body)
	}
	time.Sleep(150 * time.Millisecond)
	if n, q := relay.count(), relay.silent(); n != 0 || len(q) != 0 {
		t.Fatalf("auto-approved: %d alerts, silent %+v", n, q)
	}

	_, body = call(t, e.app, "POST", "/api/v1/requests", `{"type":"tv","tmdbId":2,"seasons":[1]}`, bob)
	r := decodeReq(t, body)
	if r.Status != store.StatusPending {
		t.Fatalf("show without Sonarr = %s", body)
	}
	if got := relay.waitFor(t, 1); len(got) != 1 || got[0].Event != "request.created" || got[0].ID != r.ID {
		t.Fatalf("pending show: %+v", got)
	}
}
