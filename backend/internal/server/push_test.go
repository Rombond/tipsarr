package server_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

type pushItem struct {
	Platform string `json:"platform"`
	Token    string `json:"token"`
	Event    string `json:"event"`
	ID       string `json:"id"`
	Lang     string `json:"lang"`
	Server   string `json:"server"`

	Background bool `json:"background"`
	Live       *struct {
		Stage        string `json:"stage"`
		Percent      int    `json:"percent"`
		End          bool   `json:"end"`
		DismissAfter int    `json:"dismissAfter"`
		Priority     string `json:"priority"`
	} `json:"live"`
}

// fakeRelay records what Tipsarr sends to the push relay.
type fakeRelay struct {
	srv   *httptest.Server
	mu    sync.Mutex
	items []pushItem
	quiet []pushItem // background pushes, kept apart from alerts
}

func (r *fakeRelay) silent() []pushItem {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]pushItem(nil), r.quiet...)
}

func newFakeRelay(t *testing.T) *fakeRelay {
	t.Helper()
	r := &fakeRelay{}
	r.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Header.Get("Authorization") != "Bearer pr_relaykey" {
			w.WriteHeader(401)
			return
		}
		var body struct{ Items []pushItem }
		_ = json.NewDecoder(req.Body).Decode(&body)
		r.mu.Lock()
		for _, it := range body.Items {
			if it.Background {
				r.quiet = append(r.quiet, it)
			} else {
				r.items = append(r.items, it)
			}
		}
		r.mu.Unlock()
		out := make([]map[string]string, len(body.Items))
		for i := range out {
			out[i] = map[string]string{"status": "sent"}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"items": out})
	}))
	t.Cleanup(r.srv.Close)
	return r
}

func (r *fakeRelay) waitFor(t *testing.T, n int) []pushItem {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		r.mu.Lock()
		got := append([]pushItem(nil), r.items...)
		r.mu.Unlock()
		if len(got) >= n {
			return got
		}
		time.Sleep(10 * time.Millisecond)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	t.Fatalf("relay got %d items, want %d: %+v", len(r.items), n, r.items)
	return nil
}

func (r *fakeRelay) count() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.items)
}

const (
	iosTok     = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	androidTok = "fAkEfCmToKeN_1234567890:APA91bFakeFakeFakeFakeFakeFake"
)

func TestPushRelayEndToEnd(t *testing.T) {
	t.Parallel()
	e := newEnv(t, false)
	jfURL, admin, bobCookie := setupUsers(t, e)
	base := e.app.URL
	relay := newFakeRelay(t)
	radarr := newFakeArr(t, "radarr")
	addInstance(t, e, admin, "radarr", radarr)
	bob := appLogin(t, base, "bob", "hunter2", "Bob's iPhone")
	alice := appLogin(t, base, "alice", "secret", "Alice's Pixel")
	_ = jfURL

	status := func() bool {
		_, body := call(t, e.app, "GET", "/api/v1/status", "", bobCookie)
		var s struct{ Features struct{ Push bool } }
		_ = json.Unmarshal([]byte(body), &s)
		return s.Features.Push
	}

	// --- admin settings -------------------------------------------------------------------
	if resp, _ := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushEnabled":true}`, bobCookie); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("user settings = %d", resp.StatusCode)
	}
	if resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushEnabled":true}`, admin); resp.StatusCode != 422 || !strings.Contains(body, "push_not_configured") {
		t.Fatalf("enable without relay = %d %s", resp.StatusCode, body)
	}
	if resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushRelayUrl":"not a url"}`, admin); resp.StatusCode != 422 || !strings.Contains(body, "invalid_push_url") {
		t.Fatalf("bad url = %d %s", resp.StatusCode, body)
	}
	resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushRelayUrl":"`+relay.srv.URL+`/","pushRelayKey":"pr_relaykey"}`, admin)
	if resp.StatusCode != 200 || strings.Contains(body, "pr_relaykey") || !strings.Contains(body, `"pushRelayKeyConfigured":true`) || !strings.Contains(body, `"pushEnabled":false`) {
		t.Fatalf("save relay = %d %s", resp.StatusCode, body)
	}
	if status() {
		t.Fatal("features.push must stay false until push is enabled")
	}
	if resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushEnabled":true}`, admin); resp.StatusCode != 200 || !strings.Contains(body, `"pushEnabled":true`) {
		t.Fatalf("enable = %d %s", resp.StatusCode, body)
	}
	if !status() {
		t.Fatal("features.push should be true")
	}

	// --- device registration ----------------------------------------------------------------
	reg := func(token, tok, body string) (*http.Response, string) {
		return bearerCall(t, base, "PUT", "/api/v1/me/devices/current", body, token)
	}
	if resp, _ := call(t, e.app, "PUT", "/api/v1/me/devices/current", `{"pushToken":"`+iosTok+`"}`, bobCookie); resp.StatusCode != 422 {
		t.Fatalf("web session registered a device: %d", resp.StatusCode)
	}
	if resp, body := reg(bob, "", `{"pushToken":"zzzz-not-an-apns-token-zzzz-zzzz"}`); resp.StatusCode != 422 || !strings.Contains(body, "invalid_push_token") {
		t.Fatalf("bad token = %d %s", resp.StatusCode, body)
	}
	if resp, _ := bearerCall(t, base, "GET", "/api/v1/me/devices/current", "", bob); resp.StatusCode != 404 {
		t.Fatalf("before register = %d", resp.StatusCode)
	}
	resp, body = reg(bob, "", `{"pushToken":"`+iosTok+`","language":"fr-CA","sandbox":true,"server":"Tipsarr.Example.org"}`)
	if resp.StatusCode != 200 || strings.Contains(body, iosTok) || !strings.Contains(body, `"categories":7`) || !strings.Contains(body, `"language":"fr"`) || !strings.Contains(body, `"platform":"ios"`) {
		t.Fatalf("register = %d %s", resp.StatusCode, body)
	}
	// Alice's login used platform ios in appLogin; register an Android-looking token via a second login
	body2 := `{"username":"alice","password":"secret","platform":"android","deviceName":"Pixel","appVersion":"1.0.0"}`
	_, out := bearerCall(t, base, "POST", "/api/v1/auth/token", body2, "")
	var tb struct{ Token string }
	_ = json.Unmarshal([]byte(out), &tb)
	if resp, body := reg(tb.Token, "", `{"pushToken":"`+androidTok+`","language":"en"}`); resp.StatusCode != 200 || !strings.Contains(body, `"platform":"android"`) {
		t.Fatalf("android register = %d %s", resp.StatusCode, body)
	}
	_ = alice
	if resp, body := reg(bob, "", `{"pushToken":"`+iosTok+`","server":"evil.example/login"}`); resp.StatusCode != 422 || !strings.Contains(body, "invalid_server") {
		t.Fatalf("bad server = %d %s", resp.StatusCode, body)
	}
	// refresh keeps the toggles unless they are sent
	reg(bob, "", `{"pushToken":"`+iosTok+`","categories":1}`)
	if _, body := reg(bob, "", `{"pushToken":"`+iosTok+`"}`); !strings.Contains(body, `"categories":1`) {
		t.Fatalf("refresh changed categories: %s", body)
	}
	// an app that completes alerts says so at every registration; one that does not (older) turns it off
	if _, body := reg(bob, "", `{"pushToken":"`+iosTok+`","enrich":true}`); !strings.Contains(body, `"enrich":true`) || !strings.Contains(body, `"categories":1`) {
		t.Fatalf("enrich not kept: %s", body)
	}
	if _, body := bearerCall(t, base, "GET", "/api/v1/me/devices/current", "", bob); !strings.Contains(body, `"enrich":true`) {
		t.Fatalf("enrich not stored: %s", body)
	}
	if _, body := reg(bob, "", `{"pushToken":"`+iosTok+`"}`); strings.Contains(body, `"enrich"`) {
		t.Fatalf("enrich kept for an app that does not send it: %s", body)
	}
	if resp, _ := reg(bob, "", `{"pushToken":"`+iosTok+`","categories":9}`); resp.StatusCode != 422 {
		t.Fatalf("categories out of range = %d", resp.StatusCode)
	}
	if resp, body := bearerCall(t, base, "GET", "/api/v1/me/devices/current", "", bob); resp.StatusCode != 200 || strings.Contains(body, iosTok) {
		t.Fatalf("get device = %d %s", resp.StatusCode, body)
	}

	// --- events reach the right devices --------------------------------------------------------
	resp, body = call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":5}`, bobCookie)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create = %d %s", resp.StatusCode, body)
	}
	v := decodeReq(t, body)
	got := relay.waitFor(t, 1) // the new request goes to the admin's Android phone, not to bob
	if got[0].Token != androidTok || got[0].Event != "request.created" || got[0].ID != v.ID || got[0].Platform != "android" || got[0].Lang != "en" {
		t.Fatalf("admin push = %+v", got[0])
	}

	// bob only wants category 1 (his requests), so the decline reaches him, in French
	if resp, body := call(t, e.app, "POST", "/api/v1/requests/"+v.ID+"/decline", `{"reason":"no"}`, admin); resp.StatusCode != 200 {
		t.Fatalf("decline = %d %s", resp.StatusCode, body)
	}
	got = relay.waitFor(t, 2)
	if got[1].Token != iosTok || got[1].Event != "request.declined" || got[1].ID != v.ID || got[1].Lang != "fr" || got[1].Server != "tipsarr.example.org" {
		t.Fatalf("requester push = %+v", got[1])
	}
	time.Sleep(100 * time.Millisecond)
	if relay.count() != 2 {
		t.Fatalf("the admin who declined must not be notified: %+v", relay.items)
	}

	// --- signing out ends the registration ----------------------------------------------------
	if resp, _ := bearerCall(t, base, "DELETE", "/api/v1/me/devices/current", "", bob); resp.StatusCode != 204 {
		t.Fatalf("unregister = %d", resp.StatusCode)
	}
	if resp, _ := bearerCall(t, base, "GET", "/api/v1/me/devices/current", "", bob); resp.StatusCode != 404 {
		t.Fatalf("after unregister = %d", resp.StatusCode)
	}
	reg(bob, "", `{"pushToken":"`+iosTok+`"}`)
	if resp, _ := bearerCall(t, base, "POST", "/api/v1/auth/logout", "", bob); resp.StatusCode/100 != 2 {
		t.Fatalf("logout = %d", resp.StatusCode)
	}
	devs, err := e.st.DevicesFor(context.Background(), nil, true)
	if err != nil || len(devs) != 1 || devs[0].PushToken != androidTok {
		t.Fatalf("admin devices %+v %v", devs, err)
	}
	var left int
	_ = e.st.DB.NewSelect().TableExpr("devices").ColumnExpr("count(*)").Scan(context.Background(), &left)
	if left != 1 {
		t.Fatalf("devices after logout = %d, want 1", left)
	}

	// --- turning push off stops everything ----------------------------------------------------
	call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushEnabled":false}`, admin)
	if status() {
		t.Fatal("features.push should be false")
	}
	before := relay.count()
	call(t, e.app, "POST", "/api/v1/requests", `{"type":"movie","tmdbId":6}`, bobCookie)
	time.Sleep(150 * time.Millisecond)
	if relay.count() != before {
		t.Fatal("push sent while disabled")
	}
	// clearing the relay key also switches it off
	call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushEnabled":true}`, admin)
	if resp, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushRelayKey":""}`, admin); resp.StatusCode != 200 || !strings.Contains(body, `"pushEnabled":false`) {
		t.Fatalf("clear key = %d %s", resp.StatusCode, body)
	}
}

func TestPushOpenRegistration(t *testing.T) {
	t.Parallel()
	e := newEnv(t, true)
	_, admin, bob := setupUsers(t, e)
	var mu sync.Mutex
	var bodies []map[string]any
	refuse := ""
	relay := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		var b map[string]any
		_ = json.NewDecoder(r.Body).Decode(&b)
		bodies = append(bodies, b)
		if refuse != "" {
			w.Header().Set("Retry-After", "60")
			code := map[string]int{"registration_closed": 403, "registration_cap": 429, "invalid_install_id": 400}[refuse]
			w.WriteHeader(code)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": refuse})
			return
		}
		w.WriteHeader(http.StatusCreated)
		_ = json.NewEncoder(w).Encode(map[string]any{"key": "pr_public", "keyId": 3, "app": "tipsarr", "rotated": false, "dailyQuota": 200})
	}))
	defer relay.Close()

	if resp, _ := call(t, e.app, "POST", "/api/v1/admin/push/register", `{"relayUrl":"`+relay.URL+`"}`, bob); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("non-admin register = %d", resp.StatusCode)
	}
	if _, body := call(t, e.app, "GET", "/api/v1/admin/settings", "", admin); !strings.Contains(body, `"pushDefaultRelayUrl":"https://push.brebond.com"`) {
		t.Fatalf("default relay missing: %s", body)
	}
	resp, body := call(t, e.app, "POST", "/api/v1/admin/push/register", `{"relayUrl":"`+relay.URL+`/"}`, admin)
	if resp.StatusCode != 200 || strings.Contains(body, "pr_public") || !strings.Contains(body, `"pushEnabled":true`) ||
		!strings.Contains(body, `"pushKeyPublic":true`) || !strings.Contains(body, `"pushDailyQuota":200`) {
		t.Fatalf("register = %d %s", resp.StatusCode, body)
	}
	mu.Lock()
	if bodies[0]["app"] != "tipsarr" || bodies[0]["installId"] == "" {
		t.Fatalf("register body %v", bodies[0])
	}
	id := bodies[0]["installId"]
	mu.Unlock()

	for code, want := range map[string]string{"registration_closed": "push_register_closed", "registration_cap": "push_register_busy", "invalid_install_id": "push_register_refused"} {
		mu.Lock()
		refuse = code
		mu.Unlock()
		if _, body := call(t, e.app, "POST", "/api/v1/admin/push/register", `{"relayUrl":"`+relay.URL+`"}`, admin); !strings.Contains(body, want) {
			t.Fatalf("%s: %s", code, body)
		}
	}
	mu.Lock()
	if bodies[len(bodies)-1]["installId"] != id {
		t.Fatal("install id changed between registrations")
	}
	mu.Unlock()
	// a refused registration keeps the working key
	if _, body := call(t, e.app, "GET", "/api/v1/admin/settings", "", admin); !strings.Contains(body, `"pushKeyPublic":true`) {
		t.Fatalf("after refusals: %s", body)
	}
	// a key pasted by hand is no longer public
	if _, body := call(t, e.app, "PUT", "/api/v1/admin/settings", `{"pushRelayKey":"pr_manual"}`, admin); !strings.Contains(body, `"pushKeyPublic":false`) {
		t.Fatalf("manual key: %s", body)
	}
	relay.Close()
	if resp, body := call(t, e.app, "POST", "/api/v1/admin/push/register", `{"relayUrl":"`+relay.URL+`"}`, admin); resp.StatusCode != 502 || !strings.Contains(body, "push_relay_unreachable") {
		t.Fatalf("unreachable = %d %s", resp.StatusCode, body)
	}
}
