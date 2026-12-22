package push

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// strictRelay answers like push-relay: unknown fields are refused with 400 for the whole batch, nothing sent.
// knowsEnrich=false is a relay older than the field.
type strictRelay struct {
	mu          sync.Mutex
	knowsEnrich bool
	calls       int
	bodies      []string // accepted ones, as received
	sent        []map[string]any
}

func (r *strictRelay) ServeHTTP(w http.ResponseWriter, req *http.Request) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.calls++
	raw, _ := io.ReadAll(req.Body)
	var body struct{ Items []map[string]any }
	if err := json.NewDecoder(bytes.NewReader(raw)).Decode(&body); err != nil {
		w.WriteHeader(400)
		return
	}
	for _, it := range body.Items {
		if _, ok := it["enrich"]; ok && !r.knowsEnrich {
			w.WriteHeader(400)
			io.WriteString(w, `{"error":"invalid JSON body"}`)
			return
		}
	}
	r.bodies = append(r.bodies, string(raw))
	r.sent = append(r.sent, body.Items...)
	out := make([]result, len(body.Items))
	for i := range out {
		out[i].Status = "sent"
	}
	json.NewEncoder(w).Encode(map[string]any{"items": out})
}

func enrichSetup(t *testing.T, knows bool) (*fixture, *strictRelay) {
	t.Helper()
	f := setup(t, false)
	r := &strictRelay{knowsEnrich: knows}
	srv := httptest.NewServer(r)
	t.Cleanup(srv.Close)
	f.st.SetSetting(context.Background(), SettingURL, srv.URL)
	f.device(t, "bob", "s1", "ios", "tok-new", "en", store.PushAll)
	d, err := f.st.DeviceBySession(context.Background(), "s1")
	if err != nil {
		t.Fatal(err)
	}
	d.Enrich = true
	if err := f.st.SaveDevice(context.Background(), d); err != nil {
		t.Fatal(err)
	}
	f.device(t, "bob", "s2", "android", "tok-old", "en", store.PushAll)
	return f, r
}

var duneAvailable = notify.PushEvent{Name: "request.available", ID: "req42", Users: []string{"bob"}, Subject: "Dune"}

func TestEnrichOnlyForDevicesThatAskedForIt(t *testing.T) {
	f, r := enrichSetup(t, true)
	if err := f.svc.send(context.Background(), duneAvailable); err != nil {
		t.Fatal(err)
	}
	if len(r.sent) != 2 || r.calls != 1 {
		t.Fatalf("%d calls, %v", r.calls, r.sent)
	}
	for _, it := range r.sent {
		if v, has := it["enrich"]; (it["token"] == "tok-new") != (v == true) || (it["token"] == "tok-old" && has) {
			t.Fatalf("%v", it)
		}
	}
}

// Privacy and anti-spoofing: with a public key the relay gets the event, an id and the server's host, nothing else.
func TestPublicKeySendsNoTitleNameOrPoster(t *testing.T) {
	f, r := enrichSetup(t, true)
	ctx := context.Background()
	f.st.SetSetting(ctx, SettingKeyPublic, "true")
	f.st.SetSetting(ctx, SettingText, "true") // even when the setting was left on
	allowed := []string{"platform", "token", "sandbox", "event", "id", "lang", "server", "enrich"}
	for name := range categories {
		ev := notify.PushEvent{Name: name, ID: "req42", Users: []string{"bob"}, Subject: "Dune"}
		if err := f.svc.send(ctx, ev); err != nil {
			t.Fatal(err)
		}
	}
	if len(r.sent) != 2*len(categories) {
		t.Fatalf("sent %d", len(r.sent))
	}
	for _, it := range r.sent {
		for k := range it {
			if !slices.Contains(allowed, k) {
				t.Errorf("%v: field %q sent to the relay", it["event"], k)
			}
		}
	}
	for _, b := range r.bodies {
		for _, private := range []string{"Dune", "bob", "poster", ".jpg"} {
			if strings.Contains(b, private) {
				t.Errorf("%q went to the relay: %s", private, b)
			}
		}
	}
}

func TestRelayWithoutEnrichStillGetsEveryAlert(t *testing.T) {
	f, r := enrichSetup(t, false)
	f.svc.SetRetryDelays() // no retry: the fallback must not depend on one
	ctx := context.Background()
	if err := f.svc.send(ctx, duneAvailable); err != nil {
		t.Fatal(err)
	}
	if len(r.sent) != 2 || r.calls != 2 {
		t.Fatalf("%d calls, sent %v", r.calls, r.sent)
	}
	// it is not asked again for a while
	f.svc.send(ctx, duneAvailable)
	if len(r.sent) != 4 || r.calls != 3 {
		t.Fatalf("second alert: %d calls, sent %d", r.calls, len(r.sent))
	}
	// then an updated relay gets the new format
	r.mu.Lock()
	r.knowsEnrich = true
	r.mu.Unlock()
	f.svc.enrichMu.Lock()
	f.svc.enrichOffUntil = f.svc.enrichOffUntil.Add(-2 * enrichRetry)
	f.svc.enrichMu.Unlock()
	f.svc.send(ctx, duneAvailable)
	if last := r.bodies[len(r.bodies)-1]; !strings.Contains(last, `"enrich":true`) {
		t.Fatalf("still off: %s", last)
	}
}

func TestOtherRefusalsAreNotRepeatedForever(t *testing.T) {
	f, _ := enrichSetup(t, true)
	calls := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { calls++; w.WriteHeader(400) }))
	defer srv.Close()
	f.svc.SetRetryDelays()
	f.st.SetSetting(context.Background(), SettingURL, srv.URL)
	f.svc.send(context.Background(), duneAvailable)
	if calls != 2 { // with the field, then without
		t.Fatalf("%d calls", calls)
	}
}
