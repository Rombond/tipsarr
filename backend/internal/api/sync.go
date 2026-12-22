package api

import (
	"context"
	"crypto/subtle"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/library"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/danielgtaylor/huma/v2"
)

type syncStatusBody struct {
	CanSync bool          `json:"canSync" doc:"True when a Jellyfin API key is saved"`
	Movies  int64         `json:"movies" doc:"Movies currently known in the Jellyfin library"`
	Shows   int64         `json:"shows" doc:"Shows currently known in the Jellyfin library"`
	Jobs    []jobs.Status `json:"jobs"`
}

type webhookInput struct {
	Header string `header:"X-Tipsarr-Token" doc:"The shared secret (preferred: a header does not end up in proxy and access logs)"`
	Token  string `query:"token" doc:"Deprecated (will be removed in a future major version): the same secret in the address, still accepted so existing set-ups keep working, but addresses end up in logs"`
	Body   struct {
		NotificationType string `json:"NotificationType,omitempty" doc:"Jellyfin webhook plugin event, e.g. PlaybackStop or ItemAdded"`
		UserID           string `json:"UserId,omitempty"`
		ItemType         string `json:"ItemType,omitempty"`
	}
}

func registerSync(api huma.API, d Deps) {
	sec := []map[string][]string{{"session": {}}, {"bearer": {}}}
	adminErrs := []int{http.StatusUnauthorized, http.StatusForbidden}

	huma.Register(api, huma.Operation{
		OperationID: "syncStatus", Method: http.MethodGet, Path: "/admin/sync",
		Summary: "Library / history sync status (admin)", Tags: []string{"admin"}, Security: sec, Errors: adminErrs,
	}, func(ctx context.Context, _ *struct{}) (*struct{ Body syncStatusBody }, error) {
		if _, err := requireCan(ctx, perms.ManageSettings); err != nil {
			return nil, err
		}
		movies, shows, err := d.Store.LibraryCounts(ctx)
		if err != nil {
			return nil, err
		}
		st, err := d.Jobs.Statuses(ctx)
		if err != nil {
			return nil, err
		}
		return &struct{ Body syncStatusBody }{syncStatusBody{CanSync: d.Library.Configured(ctx), Movies: movies, Shows: shows, Jobs: st}}, nil
	})

	huma.Register(api, huma.Operation{
		OperationID: "runSyncJob", Method: http.MethodPost, Path: "/admin/sync/{job}",
		Summary: "Run a sync job now, in the background (admin)", Tags: []string{"admin"}, Security: sec,
		DefaultStatus: http.StatusAccepted,
		Errors:        append(adminErrs, http.StatusConflict, http.StatusServiceUnavailable),
	}, func(ctx context.Context, in *struct {
		Job string `path:"job" enum:"library-sync,history-sync,boxoffice-refresh,servarr-import,playback-sync,ytdlp-update,imdb-ratings"`
	}) (*struct{}, error) {
		if _, err := requireCan(ctx, perms.ManageSettings); err != nil {
			return nil, err
		}
		// these jobs do not read Jellyfin, so they run without its API key
		if in.Job != "boxoffice-refresh" && in.Job != "servarr-import" && in.Job != "ytdlp-update" && in.Job != "imdb-ratings" && !d.Library.Configured(ctx) {
			return nil, fail(503, "jellyfin_key_missing", "save a Jellyfin API key in Settings first")
		}
		switch err := d.Jobs.RunNow(ctx, in.Job); {
		case errors.Is(err, jobs.ErrAlreadyRunning):
			return nil, fail(409, "job_running", "job is already running")
		case err != nil:
			return nil, err
		}
		return &struct{}{}, nil
	})

	huma.Register(api, huma.Operation{
		OperationID: "jellyfinWebhook", Method: http.MethodPost, Path: "/hooks/jellyfin",
		Summary:     "Receives Jellyfin webhook events (shared-secret token)",
		Description: "Send the secret in the X-Tipsarr-Token header (the Webhook plugin's Generic destination can add request headers); the token query parameter still works. Configure the Jellyfin Webhook plugin with a Generic destination pointing here and a template like {\"NotificationType\":\"{{NotificationType}}\",\"UserId\":\"{{UserId}}\",\"ItemType\":\"{{ItemType}}\"}. Library events refresh the library; everything else refreshes that user's watch history (debounced).",
		Tags:        []string{"hooks"}, DefaultStatus: http.StatusNoContent,
		Errors: []int{http.StatusUnauthorized},
	}, func(ctx context.Context, in *webhookInput) (*struct{}, error) {
		secret, err := webhookSecret(ctx, d)
		if err != nil {
			return nil, err
		}
		given := in.Header
		if given == "" {
			given = in.Token
		}
		if subtle.ConstantTimeCompare([]byte(given), []byte(secret)) != 1 {
			return nil, fail(401, "invalid_token", "invalid token")
		}
		if in.Header == "" {
			webhookQueryWarning.Do(func() {
				slog.Warn("Jellyfin webhook: the secret is sent in the address (?token=), which is deprecated and ends up in logs; " +
					"send it in the X-Tipsarr-Token header instead (see Settings > Jellyfin). The address form will be removed in a future major version")
			})
		}
		if err := d.Store.SetSetting(ctx, settingWebhookLastAt, strconv.FormatInt(time.Now().Unix(), 10)); err != nil {
			slog.Warn("Jellyfin webhook: save last received", "err", err)
		}
		switch in.Body.NotificationType {
		case "ItemAdded", "ItemDeleted":
			d.Library.QueueLibrary()
		default:
			d.Library.QueueUserHistory(library.NormalizeID(in.Body.UserID))
		}
		return &struct{}{}, nil
	})
}

// jellyfinHookPlainText lets the Jellyfin webhook post its JSON body as text/plain: the plugin's
// Generic destination sends that content type unless a Content-Type header is added, and the
// request would otherwise be refused (415) with only a warning in Jellyfin's log. Only this path:
// elsewhere text/plain stays refused, as browsers send it cross-site without a preflight.
func jellyfinHookPlainText(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && r.URL.Path == "/api/v1/hooks/jellyfin" &&
			strings.HasPrefix(strings.ToLower(r.Header.Get("Content-Type")), "text/plain") {
			r.Header.Set("Content-Type", "application/json")
		}
		next.ServeHTTP(w, r)
	})
}

// webhookQueryWarning logs the ?token= deprecation once per process.
var webhookQueryWarning sync.Once
