package push

import (
	"log/slog"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/store"
)

// Alerts completed by the phone. The relay gets "enrich": true and nothing else more: the app then fetches the
// title, the names and the poster from this server before showing the alert.

// enrichRetry is how long a relay that refused the field is not asked again.
const enrichRetry = time.Hour

// wantsEnrich: the app said it completes alerts, and this relay did not refuse the field lately.
func (s *Service) wantsEnrich(relayURL string, d *store.Device) bool {
	if !d.Enrich {
		return false
	}
	s.enrichMu.Lock()
	defer s.enrichMu.Unlock()
	return s.enrichOffURL != relayURL || !time.Now().Before(s.enrichOffUntil)
}

// enrichRefused notes a relay older than the field: it answers 400 to the whole batch without sending any of it.
func (s *Service) enrichRefused(relayURL string) {
	s.enrichMu.Lock()
	defer s.enrichMu.Unlock()
	if s.enrichOffURL != relayURL || time.Now().After(s.enrichOffUntil) {
		slog.Warn("push relay does not support detailed alerts, sending generic ones (update push-relay)")
	}
	s.enrichOffURL, s.enrichOffUntil = relayURL, time.Now().Add(enrichRetry)
}

func anyEnriched(items []item) bool {
	for i := range items {
		if items[i].Enrich {
			return true
		}
	}
	return false
}
