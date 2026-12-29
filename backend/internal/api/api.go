// Package api holds the HTTP handlers. Handlers stay thin: parse, authorize, call a
// service, return. Business logic lives in the service packages.
package api

import (
	"context"
	"github.com/Rombond/tipsarr/backend/internal/follow"
	"net"
	"net/http"
	"strings"

	"github.com/Rombond/tipsarr/backend/internal/auth"
	"github.com/Rombond/tipsarr/backend/internal/avatars"
	"github.com/Rombond/tipsarr/backend/internal/boxoffice"
	"github.com/Rombond/tipsarr/backend/internal/clientip"
	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/imdb"
	"github.com/Rombond/tipsarr/backend/internal/issues"
	"github.com/Rombond/tipsarr/backend/internal/jobs"
	"github.com/Rombond/tipsarr/backend/internal/library"
	"github.com/Rombond/tipsarr/backend/internal/marks"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/push"
	"github.com/Rombond/tipsarr/backend/internal/ratings"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/stats"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/Rombond/tipsarr/backend/internal/suggestions"
	"github.com/Rombond/tipsarr/backend/internal/teasers"
	"github.com/Rombond/tipsarr/backend/internal/trailers"
	"github.com/danielgtaylor/huma/v2"
	"github.com/danielgtaylor/huma/v2/adapters/humachi"
	"github.com/go-chi/chi/v5"
)

// Version is the release; the image build sets it with -ldflags "-X .../internal/api.Version=<tag>".
var Version = "dev"

// specVersion is the version written in the OpenAPI document; it stays fixed so the generated clients do not change at every release.
const specVersion = "0.1.0"

// APIVersion is bumped only for a breaking change to /api/v1 (apps then need an update); additions never bump it.
const APIVersion = 1

// SettingMinAppVersion is the oldest mobile app version allowed (a settings key, empty = any).
const SettingMinAppVersion = "app.min_version"

type Deps struct {
	Stats         *stats.Service
	Ratings       *ratings.Service
	Store         *store.Store
	Auth          *auth.Service
	Media         *media.Service
	Library       *library.Service
	Requests      *requests.Service
	Issues        *issues.Service
	Avatars       *avatars.Service
	Suggestions   *suggestions.Service
	Teasers       *teasers.Service
	Trailers      *trailers.Service // optional: trailer files from the resolver sidecar
	BoxOffice     *boxoffice.Service
	IMDB          *imdb.Service // show and episode IMDb ratings (job imdb-ratings)
	Marks         *marks.Service
	LoginLimiter  *auth.Limiter // optional
	SetupToken    string        // required by POST /setup when non-empty (set by main on a fresh install)
	SecureCookies bool          // always mark the session cookie Secure (otherwise only over TLS or behind X-Forwarded-Proto: https)
	// ClientIP resolves the visitor address from trusted proxies' headers (nil = private ranges trusted).
	ClientIP  *clientip.Resolver
	Hub       *events.Hub
	Notify    *notify.Service
	Push      *push.Service   // optional
	Follow    *follow.Service // optional: requests followed from the apps (off in the demo)
	Jobs      *jobs.Manager
	DryRun    bool   // global: nothing is ever sent to Radarr/Sonarr
	ConfigDir string // image cache lives under here
	// NoSeerrAPI leaves out the Seerr-compatible API (/seerr); the demo never has it.
	NoSeerrAPI bool
	// Demo: a throwaway public sandbox (TIPSARR_DEMO_MODE): see internal/demo.
	Demo bool
	// ImageBaseURL overrides the TMDB image host (tests).
	ImageBaseURL string
	// TVDBImageURL overrides TheTVDB's image host (tests).
	TVDBImageURL string
}

type userCtxKey struct{}
type ipCtxKey struct{}
type sessionCtxKey struct{}

// Services always return non-nil slices; keeps generated TS types free of `| null`. Set once here: it is a huma
// package global, and writing it from NewHuma raced when several servers start at once (parallel tests).
func init() { huma.DefaultArrayNullable = false }

// NewHuma mounts the API on r under /api/v1 and returns the huma API (used to export the spec).
func NewHuma(r chi.Router, d Deps) huma.API {
	cfg := huma.DefaultConfig("Tipsarr", specVersion)
	cfg.Servers = []*huma.Server{{URL: "/api/v1"}}
	cfg.CreateHooks = nil // no "$schema" link fields in responses
	cfg.DocsPath = ""     // spec only; no bundled docs UI
	cfg.Transformers = append(cfg.Transformers, hideInternalErrors)
	cfg.Components.SecuritySchemes = map[string]*huma.SecurityScheme{
		"session": {Type: "apiKey", In: "cookie", Name: auth.CookieName},
		"bearer":  {Type: "http", Scheme: "bearer"}, // the same token, for apps (from POST /auth/token)
	}

	var api huma.API
	r.Route("/api/v1", func(r chi.Router) {
		r.Use(sessionMiddleware(d), jellyfinHookPlainText)
		api = humachi.New(r, cfg)
		registerSystem(api, d)
		registerSetup(api, d)
		registerAuth(api, d)
		registerDiscover(api, d)
		registerAdmin(api, d)
		registerSync(api, d)
		registerRequests(api, d)
		registerSuggestions(api, d)
		registerTeasers(api, d)
		registerTeaserFiles(api, d)
		registerTrailer(api, d)
		registerBoxOffice(api, d)
		registerProfile(api, d)
		registerSessions(api, d)
		registerDevices(api, d)
		registerFollows(api, d)
		registerIssues(api, d)
		registerOIDC(api, d)
		registerMarks(api, d)
		registerUsers(api, d)
		registerHistorySources(api, d)
		registerPermissions(api, d)
		registerServarr(api, d)
		registerWebhooks(api, d)
		registerLDAPImport(api, d)
		registerSecrets(api, d)
		registerLibrary(api, d)
		registerStats(api, d)
		r.Get("/events", eventsHandler(d))
		r.Get("/images/tmdb/{size}/{file}", imageHandler(d))
		r.Get("/teasers/video/{key}", teaserVideoHandler(d))
		r.Get("/images/jellyfin/{id}", jellyfinImageHandler(d))
		r.Get("/users/{id}/avatar", avatarHandler(d))
		r.Post("/me/avatar", avatarUploadHandler(d))
		r.Delete("/me/avatar", avatarUploadHandler(d))
		r.Get("/auth/oidc/login", oidcLoginHandler(d))
		r.Get("/auth/oidc/callback", oidcCallbackHandler(d))
	})
	return api
}

// sessionMiddleware loads the session user (if any) into the request context.
func sessionMiddleware(d Deps) func(http.Handler) http.Handler {
	a, st := d.Auth, d.Store
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			r = r.WithContext(context.WithValue(r.Context(), ipCtxKey{}, remoteIP(r)))
			token, fromCookie := requestToken(r)
			if token != "" {
				if u, sess, err := a.Authenticate(r.Context(), token); err == nil {
					if sess.Renewed && fromCookie {
						setSessionCookie(w, r, d.SecureCookies, token, int(a.SessionTTL().Seconds()))
					}
					r = r.WithContext(context.WithValue(r.Context(), sessionCtxKey{}, sess))
					// A profile without a saved language follows the language the interface shows
					// (sent by the app), so titles and overviews match the screen. In-memory only.
					if h := r.Header.Get("X-Tipsarr-Language"); u.Language == "" && languageRe.MatchString(h) {
						u.Language = h
					}
					if u.Language == "" { // then the app-wide default, if the admin set one
						u.Language, _ = st.GetSetting(r.Context(), media.SettingDefaultLanguage)
					}
					r = r.WithContext(context.WithValue(r.Context(), userCtxKey{}, u))
				}
			}
			// A dashboard key (X-Api-Key) reads everything as an admin and never writes.
			if userFrom(r.Context()) == nil && r.Header.Get(apiKeyHeader) != "" {
				if saved, _ := st.GetSetting(r.Context(), settingAPIKey); apiKeyMatches(r, saved) {
					if !readOnlyMethod(r.Method) {
						writeCodedError(w, http.StatusForbidden, "api_key_read_only", "the API key can only read")
						return
					}
					u := apiKeyUser()
					u.Language, _ = st.GetSetting(r.Context(), media.SettingDefaultLanguage)
					r = r.WithContext(context.WithValue(r.Context(), userCtxKey{}, u))
				}
			}
			next.ServeHTTP(w, r)
		})
	}
}

// requestToken is the session token of a request: an `Authorization: Bearer` header (apps) or the
// session cookie (browsers).
func requestToken(r *http.Request) (token string, fromCookie bool) {
	if h := r.Header.Get("Authorization"); len(h) > 7 && strings.EqualFold(h[:7], "bearer ") {
		return strings.TrimSpace(h[7:]), false
	}
	if c, err := r.Cookie(auth.CookieName); err == nil {
		return c.Value, true
	}
	return "", false
}

func setSessionCookie(w http.ResponseWriter, r *http.Request, force bool, token string, maxAge int) {
	http.SetCookie(w, &http.Cookie{
		Name: auth.CookieName, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode,
		Secure: cookieSecure(force, r.Header.Get("X-Forwarded-Proto"), r.TLS != nil), MaxAge: maxAge,
	})
}

// cookieSecure: TIPSARR_COOKIE_SECURE=true always sets the Secure flag; otherwise it follows the request
// (TLS, or a proxy saying X-Forwarded-Proto: https).
func cookieSecure(force bool, proto string, tls bool) bool {
	return force || tls || strings.EqualFold(proto, "https")
}

func sessionFrom(ctx context.Context) *store.Session {
	s, _ := ctx.Value(sessionCtxKey{}).(*store.Session)
	return s
}

func userFrom(ctx context.Context) *store.User {
	u, _ := ctx.Value(userCtxKey{}).(*store.User)
	return u
}

// requireUser returns the logged-in user or a 401 error.
func requireUser(ctx context.Context) (*store.User, error) {
	if u := userFrom(ctx); u != nil {
		return u, nil
	}
	return nil, fail(401, "login_required", "login required")
}

// requireAdmin returns the logged-in admin or a 401/403 error.
func requireAdmin(ctx context.Context) (*store.User, error) {
	u, err := requireUser(ctx)
	if err != nil {
		return nil, err
	}
	if u.Role != store.RoleAdmin {
		return nil, fail(403, "admin_only", "admin only")
	}
	return u, nil
}

// requireCan returns the logged-in user if they have every one of the flags (admins always do), else a 403.
func requireCan(ctx context.Context, flags ...perms.Mask) (*store.User, error) {
	u, err := requireUser(ctx)
	if err != nil {
		return nil, err
	}
	if !u.Can(flags...) {
		return nil, fail(403, "permission_required", "you do not have permission to do this")
	}
	return u, nil
}

func chiParam(r *http.Request, name string) string { return chi.URLParam(r, name) }

// remoteIP is the client address as seen by the router (the clientip middleware has already applied
// X-Forwarded-For / X-Real-IP when the request came through a trusted proxy).
func remoteIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func clientIP(ctx context.Context) string {
	ip, _ := ctx.Value(ipCtxKey{}).(string)
	return ip
}
