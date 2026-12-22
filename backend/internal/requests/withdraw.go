package requests

import (
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// withdrawCreated takes the "New request" alert off the phones of everyone who got it (see Create), once the
// request no longer waits for a decision. was is the status it had: only a pending request has such an alert.
// The person who decided is included; the requester never got the alert.
func (s *Service) withdrawCreated(r *store.Request, was string) {
	if was != store.StatusPending {
		return
	}
	s.notify.Push(notify.PushEvent{Name: "request.created", ID: r.ID, Admins: true, Needs: int64(perms.ManageRequests), Skip: r.RequestedBy, Withdraw: true})
}
