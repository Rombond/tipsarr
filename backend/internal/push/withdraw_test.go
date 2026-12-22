package push

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// bgRelay answers /v1/push/batch like push-relay: "new" takes background pushes, "off" has them switched off
// for the app, "old" does not know the field.
type bgRelay struct {
	srv *httptest.Server

	mu     sync.Mutex
	mode   string
	status string // item status instead of "sent"
	delay  time.Duration
	calls  int              // requests holding background items
	items  []map[string]any // delivered, in order
}

func newBgRelay(t *testing.T, f *fixture, mode string) *bgRelay {
	t.Helper()
	r := &bgRelay{mode: mode}
	r.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		var body struct{ Items []map[string]any }
		_ = json.NewDecoder(req.Body).Decode(&body)
		background := false
		for _, it := range body.Items {
			_, has := it["background"]
			background = background || has
		}
		r.mu.Lock()
		delay := r.delay
		r.mu.Unlock()
		if !background {
			time.Sleep(delay)
		}
		r.mu.Lock()
		defer r.mu.Unlock()
		if background {
			r.calls++
			if r.mode == "old" {
				w.WriteHeader(http.StatusBadRequest)
				_, _ = w.Write([]byte(`{"error":"invalid JSON body"}`))
				return
			}
		}
		out := make([]result, len(body.Items))
		for i, it := range body.Items {
			switch {
			case background && r.mode == "off":
				out[i] = result{Status: "error", Error: "background pushes are off for this app"}
			case background && r.status != "":
				out[i] = result{Status: r.status, RetryAfter: 3600}
			default:
				out[i] = result{Status: "sent"}
				r.items = append(r.items, it)
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"items": out})
	}))
	t.Cleanup(r.srv.Close)
	if err := f.st.SetSetting(context.Background(), SettingURL, r.srv.URL); err != nil {
		t.Fatal(err)
	}
	return r
}

func (r *bgRelay) got() (int, []map[string]any) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.calls, append([]map[string]any(nil), r.items...)
}

func withdrawal(id string) notify.PushEvent {
	return notify.PushEvent{Name: "request.created", ID: id, Admins: true, Skip: "bob", Subject: "Inception", Withdraw: true}
}

func TestWithdrawCarriesNoText(t *testing.T) {
	f := setup(t, false)
	f.st.SetSetting(context.Background(), SettingText, "true")
	f.device(t, "alice", "sa", "android", "tok-alice", "fr", 7)
	f.device(t, "bob", "sb", "ios", "tok-bob", "en", 7)
	r := newBgRelay(t, f, "new")
	if err := f.svc.withdraw(context.Background(), withdrawal("42")); err != nil {
		t.Fatal(err)
	}
	_, items := r.got()
	if len(items) != 1 {
		t.Fatalf("items %v", items)
	}
	want := map[string]any{"platform": "android", "token": "tok-alice", "sandbox": false, "event": "request.created",
		"id": "42", "server": "tipsarr.example.org", "background": true}
	if len(items[0]) != len(want) { // the relay refuses text and presentation fields
		t.Fatalf("fields %v", items[0])
	}
	for k, v := range want {
		if items[0][k] != v {
			t.Fatalf("%s = %v, want %v", k, items[0][k], v)
		}
	}
}

func TestWithdrawFollowsTheCategoryAndDryRun(t *testing.T) {
	f := setup(t, false)
	f.device(t, "alice", "sa", "ios", "tok-alice", "en", store.PushRequests|store.PushIssues)
	r := newBgRelay(t, f, "new")
	f.svc.withdraw(context.Background(), withdrawal("1"))
	if n, _ := r.got(); n != 0 {
		t.Fatal("sent to a device without the admin category")
	}

	f = setup(t, true)
	f.device(t, "alice", "sa", "ios", "tok-alice", "en", 7)
	r = newBgRelay(t, f, "new")
	f.svc.withdraw(context.Background(), withdrawal("1"))
	if n, _ := r.got(); n != 0 {
		t.Fatal("sent in dry-run")
	}
}

// A relay without background pushes is asked once, then left alone for a while; alerts keep going.
func TestWithdrawBacksOffWithoutRelaySupport(t *testing.T) {
	for _, mode := range []string{"old", "off"} {
		t.Run(mode, func(t *testing.T) {
			ctx := context.Background()
			f := setup(t, false)
			f.device(t, "alice", "sa", "ios", "tok-alice", "en", 7)
			r := newBgRelay(t, f, mode)
			for range 3 {
				if err := f.svc.withdraw(ctx, withdrawal("1")); err != nil {
					t.Fatal(err)
				}
			}
			if n, _ := r.got(); n != 1 {
				t.Fatalf("asked %d times, want 1", n)
			}
			if f.svc.PausedUntil(ctx) != 0 {
				t.Fatal("alerts paused")
			}
			f.svc.send(ctx, notify.PushEvent{Name: "request.created", ID: "2", Admins: true})
			if _, items := r.got(); len(items) != 1 || items[0]["id"] != "2" {
				t.Fatalf("alert not sent: %v", items)
			}
			// the relay was upgraded: tried again once the wait is over
			r.mu.Lock()
			r.mode = "new"
			r.mu.Unlock()
			f.svc.withdrawals.offUntil = time.Now().Add(-time.Second)
			f.svc.withdraw(ctx, withdrawal("2"))
			if _, items := r.got(); len(items) != 2 || items[1]["background"] != true {
				t.Fatalf("not tried again: %v", items)
			}
		})
	}
}

func TestWithdrawSharesTheAlertQuota(t *testing.T) {
	ctx := context.Background()
	f := setup(t, false)
	f.device(t, "alice", "sa", "ios", "tok-alice", "en", 7)
	r := newBgRelay(t, f, "new")
	r.status = "quota_exceeded"
	f.svc.withdraw(ctx, withdrawal("1"))
	if f.svc.PausedUntil(ctx) == 0 {
		t.Fatal("not paused")
	}
	f.svc.withdraw(ctx, withdrawal("2"))
	if n, _ := r.got(); n != 1 {
		t.Fatalf("%d calls while paused", n)
	}
}

func TestWithdrawDropsDeadDevicesAndGivesUp(t *testing.T) {
	ctx := context.Background()
	f := setup(t, false)
	f.device(t, "alice", "sa", "ios", "tok-alice", "en", 7)
	r := newBgRelay(t, f, "new")
	r.status = "error"
	if err := f.svc.withdraw(ctx, withdrawal("1")); err == nil {
		t.Fatal("no error after giving up")
	}
	if n, _ := r.got(); n != 3 {
		t.Fatalf("%d attempts, want 3", n)
	}
	r.mu.Lock()
	r.status = "invalid_token"
	r.mu.Unlock()
	f.svc.withdraw(ctx, withdrawal("1"))
	if devs, _ := f.st.DevicesFor(ctx, nil, true); len(devs) != 0 {
		t.Fatalf("dead device kept: %+v", devs)
	}
}

// A request approved as it is made: the withdrawal waits for the slower alert.
func TestWithdrawNeverOvertakesTheAlert(t *testing.T) {
	f := setup(t, false)
	f.device(t, "alice", "sa", "ios", "tok-alice", "en", 7)
	r := newBgRelay(t, f, "new")
	r.delay = 100 * time.Millisecond
	f.svc.Send(notify.PushEvent{Name: "request.created", ID: "9", Admins: true, Skip: "bob"})
	f.svc.Send(withdrawal("9"))
	deadline := time.Now().Add(5 * time.Second)
	for {
		if _, items := r.got(); len(items) == 2 {
			if items[0]["background"] != nil || items[1]["background"] != true {
				t.Fatalf("order %v", items)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("timeout")
		}
		time.Sleep(5 * time.Millisecond)
	}
	f.svc.withdrawals.mu.Lock()
	defer f.svc.withdrawals.mu.Unlock()
	if len(f.svc.withdrawals.inFlight) != 0 {
		t.Fatal("finished alert still tracked")
	}
}
