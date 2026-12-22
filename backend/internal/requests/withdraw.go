package requests

import (
	"context"

	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// pushCreated tells the phones of everyone who manages requests that one waits for their decision.
func (s *Service) pushCreated(r *store.Request) {
	s.notify.Push(notify.PushEvent{Name: "request.created", ID: r.ID, Subject: r.Title, Admins: true, Needs: int64(perms.ManageRequests), Skip: r.RequestedBy})
}

// pushCreatedIfPending does it for a request whose automatic approval did not go through (no Radarr/Sonarr
// instance yet, for example), unless something else settled it meanwhile. The alert goes out even when the
// person who made the request is gone.
func (s *Service) pushCreatedIfPending(ctx context.Context, r *store.Request) {
	if cur, err := s.store.GetRequest(context.WithoutCancel(ctx), r.ID); err == nil && cur.Status == store.StatusPending {
		s.pushCreated(cur)
	}
}

// withdrawCreated takes the "New request" alert off the phones of everyone who got it (see Create), once the
// request no longer waits for a decision. was is the status it had: only a pending request has such an alert.
// The person who decided is included; the requester never got the alert.
func (s *Service) withdrawCreated(r *store.Request, was string) {
	if was != store.StatusPending {
		return
	}
	s.notify.Push(notify.PushEvent{Name: "request.created", ID: r.ID, Admins: true, Needs: int64(perms.ManageRequests), Skip: r.RequestedBy, Withdraw: true})
}
