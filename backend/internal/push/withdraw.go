package push

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// A withdrawal is a silent push (push-relay's "background": true) naming an alert that no longer matters:
// the app removes it from the phone. It carries the alert's own event and id and never any text, so an app
// tells it from the alert by what is missing: a notification to show.

// withdrawBackoff is how long withdrawals stop after the relay answered that it does not take them.
const withdrawBackoff = time.Hour

type withdrawals struct {
	mu       sync.Mutex
	inFlight map[string]chan struct{} // request.created alerts being sent, by request id; closed when done

	offURL   string    // relay that refused background pushes
	offUntil time.Time // nothing is tried there before this
	logged   string    // relay the refusal was logged for: once, until it accepts one
}

type withdrawItem struct {
	Platform   string `json:"platform"`
	Token      string `json:"token"`
	Sandbox    bool   `json:"sandbox"`
	Event      string `json:"event"`
	ID         string `json:"id"`
	Server     string `json:"server,omitempty"`
	Background bool   `json:"background"`
}

// errNoBackground: the relay is too old for background pushes, or has them off for the app.
var errNoBackground = errors.New("the relay does not take background pushes")

// track notes that the alert of a new request is being sent, so its withdrawal cannot overtake it (a request
// approved as it is made). The caller runs the returned func once the alert is out.
func (w *withdrawals) track(ev notify.PushEvent) (done func()) {
	if ev.Name != "request.created" {
		return func() {}
	}
	ch := make(chan struct{})
	w.mu.Lock()
	if w.inFlight == nil {
		w.inFlight = map[string]chan struct{}{}
	}
	w.inFlight[ev.ID] = ch
	w.mu.Unlock()
	return func() {
		w.mu.Lock()
		if w.inFlight[ev.ID] == ch {
			delete(w.inFlight, ev.ID)
		}
		w.mu.Unlock()
		close(ch)
	}
}

func (w *withdrawals) off(url string) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.offURL == url && time.Now().Before(w.offUntil)
}

func (w *withdrawals) refused(url string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.offURL, w.offUntil = url, time.Now().Add(withdrawBackoff)
	if w.logged != url {
		w.logged = url
		slog.Info("push relay does not take background pushes: alerts of handled requests stay on phones until the app is opened")
	}
}

func (w *withdrawals) accepted() {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.logged = ""
}

// startWithdraw sends the withdrawal in the background, after the alert it is about.
func (s *Service) startWithdraw(ev notify.PushEvent) {
	s.withdrawals.mu.Lock()
	alert := s.withdrawals.inFlight[ev.ID]
	s.withdrawals.mu.Unlock()
	go func() {
		if alert != nil {
			<-alert // bounded: the alert has its own timeout
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		defer cancel()
		if err := s.withdraw(ctx, ev); err != nil {
			slog.Warn("push: withdrawing an alert failed", "event", ev.Name, "err", err)
		}
	}()
}

// withdraw tells the devices that got the alert ev that it no longer matters. Best effort: the app also
// cleans up when it is opened.
func (s *Service) withdraw(ctx context.Context, ev notify.PushEvent) error {
	cfg, ok := s.load(ctx)
	if !ok || s.withdrawals.off(cfg.url) {
		return nil
	}
	devs, err := s.Targets(ctx, ev)
	if err != nil || len(devs) == 0 {
		return err
	}
	if s.dryRun {
		slog.Info("dry-run: alert not withdrawn", "event", ev.Name, "devices", len(devs))
		return nil
	}
	if s.PausedUntil(ctx) > 0 {
		return nil // background pushes share the daily quota of alerts
	}
	for start := 0; start < len(devs); start += batchSize {
		if err := s.withdrawBatch(ctx, &cfg, ev, devs[start:min(start+batchSize, len(devs))]); err != nil {
			if errors.Is(err, errNoBackground) {
				s.withdrawals.refused(cfg.url)
				return nil
			}
			var q *quotaError
			if errors.As(err, &q) {
				s.pause(ctx, q.retryAfter)
				return nil
			}
			return err
		}
	}
	return nil
}

// withdrawBatch sends one batch and retries what may pass later (network, 5xx, rate limit), like deliver.
func (s *Service) withdrawBatch(ctx context.Context, cfg *config, ev notify.PushEvent, pending []store.Device) error {
	reregistered := false
	for attempt := 0; ; attempt++ {
		results, err := s.postWithdraw(ctx, *cfg, ev, pending)
		if errors.Is(err, errUnauthorized) && cfg.public && !reregistered {
			reregistered = true
			key, rerr := s.reregister(ctx, cfg.url, cfg.key)
			if rerr != nil {
				return rerr
			}
			cfg.key = key
			results, err = s.postWithdraw(ctx, *cfg, ev, pending)
		}
		var q *quotaError
		if errors.Is(err, errNoBackground) || errors.Is(err, errUnauthorized) || errors.As(err, &q) {
			return err
		}
		var retry []store.Device
		for i, d := range pending {
			if err != nil || i >= len(results) {
				retry = append(retry, d)
				continue
			}
			switch r := results[i]; r.Status {
			case "invalid_token":
				if derr := s.store.DeleteDevice(ctx, d.ID); derr != nil {
					slog.Warn("push: drop device", "err", derr)
				}
			case "quota_exceeded":
				return &quotaError{retryAfter: max(r.RetryAfter, 1)}
			case "rate_limited", "error":
				// a batch answers 200 and puts the refusal (403 on a single push) in the item
				if strings.HasPrefix(r.Error, "background pushes are off") {
					return errNoBackground
				}
				retry = append(retry, d)
			default:
				s.withdrawals.accepted()
			}
		}
		if len(retry) == 0 {
			return nil
		}
		if attempt >= len(s.delays) {
			if err == nil {
				err = fmt.Errorf("gave up on %d devices", len(retry))
			}
			return err
		}
		pending = retry
		select {
		case <-time.After(s.delays[attempt]):
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

func (s *Service) postWithdraw(ctx context.Context, cfg config, ev notify.PushEvent, devs []store.Device) ([]result, error) {
	items := make([]withdrawItem, len(devs))
	for i, d := range devs {
		items[i] = withdrawItem{Platform: d.Platform, Token: d.PushToken, Sandbox: d.Sandbox, Event: ev.Name, ID: ev.ID, Server: d.Server, Background: true}
	}
	body, err := json.Marshal(map[string]any{"items": items})
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, cfg.url+"/v1/push/batch", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+cfg.key)
	req.Header.Set("User-Agent", "Tipsarr")
	resp, err := s.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, err
	}
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusUnauthorized:
		return nil, errUnauthorized
	case http.StatusBadRequest, http.StatusForbidden:
		// 400: a relay from before background pushes refuses the whole body for the unknown field
		return nil, errNoBackground
	case http.StatusTooManyRequests:
		var r result
		_ = json.Unmarshal(raw, &r)
		if r.Status == "quota_exceeded" || r.Error == "quota_exceeded" {
			return nil, &quotaError{retryAfter: max(r.RetryAfter, retryAfter(resp), 1)}
		}
		return nil, fmt.Errorf("relay answered HTTP %d", resp.StatusCode)
	default:
		return nil, fmt.Errorf("relay answered HTTP %d", resp.StatusCode)
	}
	var out struct {
		Items []result `json:"items"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return nil, err
	}
	return out.Items, nil
}
