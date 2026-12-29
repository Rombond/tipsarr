package api

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/auth"
	"github.com/Rombond/tipsarr/backend/internal/clients/jellyfin"
	"github.com/Rombond/tipsarr/backend/internal/issues"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/seerr"
	"github.com/Rombond/tipsarr/backend/internal/store"
	"github.com/danielgtaylor/huma/v2"
	"github.com/go-chi/chi/v5"
)

// seerrCookie is the name of Seerr's session cookie; its value here is a Tipsarr session token.
const seerrCookie = "connect.sid"

// seerrVersion is the Seerr release whose API this follows; clients read it to know what they may call.
const seerrVersion = "3.0.0"

// seerrAPI serves the part of Seerr's API that media players use, so they can be given Tipsarr's address instead of a
// Seerr server's. It is not in the OpenAPI spec: its contract is Seerr's. Every answer comes from the same services,
// with the same rights, quotas and dry-run, as Tipsarr's own API.
type seerrAPI struct{ d Deps }

type seerrHandler func(ctx context.Context, u *store.User, r *http.Request) (any, error)

// MountSeerr serves the Seerr-compatible API under /seerr/api/v1 (what a client adds to the address /seerr).
func MountSeerr(r chi.Router, d Deps) {
	s := seerrAPI{d}
	r.Route("/seerr/api/v1", func(r chi.Router) {
		r.Use(seerrSession, sessionMiddleware(d), s.renewCookie)
		notFound := func(w http.ResponseWriter, _ *http.Request) {
			seerrWrite(w, http.StatusNotFound, seerr.Obj{"message": "Tipsarr does not have this part of the Seerr API."})
		}
		r.NotFound(notFound)
		r.MethodNotAllowed(notFound)

		r.Get("/status", func(w http.ResponseWriter, _ *http.Request) {
			seerrWrite(w, 200, seerr.Obj{"version": seerrVersion, "commitTag": "tipsarr-" + Version, "updateAvailable": false, "commitsBehind": 0, "restartRequired": false})
		})
		r.Get("/settings/public", s.publicSettings)
		r.Post("/auth/jellyfin", s.login)
		r.Post("/auth/local", s.login)
		r.Post("/auth/logout", s.logout)
		r.Post("/auth/jellyfin/quickconnect/initiate", s.quickConnectStart)
		r.Get("/auth/jellyfin/quickconnect/check", s.quickConnectCheck)
		r.Post("/auth/jellyfin/quickconnect/authenticate", s.quickConnectLogin)

		get := func(path string, h seerrHandler) { r.Get(path, s.handle(200, h)) }
		post := func(path string, status int, h seerrHandler) { r.Post(path, s.handle(status, h)) }
		del := func(path string, h seerrHandler) { r.Delete(path, s.handle(204, h)) }

		get("/auth/me", func(ctx context.Context, u *store.User, _ *http.Request) (any, error) { return s.me(ctx, u) })
		get("/user/{id}", s.user)
		get("/user/{id}/quota", s.quota)
		get("/settings/discover", func(context.Context, *store.User, *http.Request) (any, error) { return []any{}, nil })

		get("/discover/trending", s.tmdbList("/trending/all/week", "", nil))
		get("/discover/movies", s.discover("movie", "", ""))
		get("/discover/movies/genre/{value}", s.discover("movie", "with_genres", ""))
		get("/discover/movies/studio/{value}", s.discover("movie", "with_companies", ""))
		get("/discover/movies/language/{value}", s.discover("movie", "with_original_language", ""))
		get("/discover/movies/upcoming", s.discover("movie", "", "primary_release_date.gte"))
		get("/discover/tv", s.discover("tv", "", ""))
		get("/discover/tv/genre/{value}", s.discover("tv", "with_genres", ""))
		get("/discover/tv/network/{value}", s.discover("tv", "with_networks", ""))
		get("/discover/tv/language/{value}", s.discover("tv", "with_original_language", ""))
		get("/discover/tv/upcoming", s.discover("tv", "", "first_air_date.gte"))
		get("/discover/genreslider/{type:movie|tv}", s.genreSlider)
		get("/discover/watchlist", s.watchlist)
		get("/genres/{type:movie|tv}", func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
			g, err := s.d.Media.Genres(ctx, optsOf(u), chiParam(r, "type"))
			return g, mediaErr(err)
		})
		get("/languages", s.tmdbRaw("/configuration/languages", true))
		get("/keyword/{id:[0-9]+}", s.tmdbRaw("/keyword/{id}", false))
		get("/studio/{id:[0-9]+}", s.tmdbRaw("/company/{id}", false))
		get("/network/{id:[0-9]+}", s.tmdbRaw("/network/{id}", false))
		get("/search", s.search)
		for _, t := range []string{"movie", "tv"} {
			get("/"+t+"/{id:[0-9]+}", s.details(t))
			get("/"+t+"/{id:[0-9]+}/similar", s.tmdbList("/"+t+"/{id}/similar", t, nil))
			get("/"+t+"/{id:[0-9]+}/recommendations", s.tmdbList("/"+t+"/{id}/recommendations", t, nil))
		}
		get("/person/{id:[0-9]+}", s.tmdbRaw("/person/{id}", false))
		get("/person/{id:[0-9]+}/combined_credits", s.credits)
		get("/collection/{id:[0-9]+}", s.collection)
		get("/media", s.recentlyAdded)
		post("/watchlist", 201, s.watchlistAdd)
		del("/watchlist/{id:[0-9]+}", s.watchlistRemove)

		get("/request", s.requestList)
		get("/request/count", s.requestCount)
		post("/request", 201, s.requestCreate)
		get("/request/{id:[0-9]+}", s.requestAct(s.d.Requests.Get))
		post("/request/{id:[0-9]+}/approve", 200, s.requestAct(func(ctx context.Context, u *store.User, id string) (*requests.View, error) {
			return s.d.Requests.Approve(ctx, u, id, nil)
		}))
		post("/request/{id:[0-9]+}/retry", 200, s.requestAct(func(ctx context.Context, u *store.User, id string) (*requests.View, error) {
			return s.d.Requests.Approve(ctx, u, id, nil)
		}))
		post("/request/{id:[0-9]+}/decline", 200, s.requestAct(func(ctx context.Context, u *store.User, id string) (*requests.View, error) {
			return s.d.Requests.Decline(ctx, u, id, "")
		}))
		del("/request/{id:[0-9]+}", func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
			id, err := s.ref(ctx, store.SeerrRequest, r)
			if err != nil {
				return nil, err
			}
			return nil, reqErr(s.d.Requests.Delete(ctx, u, id))
		})

		get("/issue", s.issueList)
		get("/issue/count", s.issueCount)
		post("/issue", 201, s.issueCreate)
		get("/issue/{id:[0-9]+}", s.issueAct(func(ctx context.Context, u *store.User, id string, _ *http.Request) (*issues.IssueThread, error) {
			return s.d.Issues.Get(ctx, u, id)
		}))
		post("/issue/{id:[0-9]+}/comment", 200, s.issueAct(func(ctx context.Context, u *store.User, id string, r *http.Request) (*issues.IssueThread, error) {
			var in struct {
				Message string `json:"message"`
			}
			if err := seerrBody(r, &in); err != nil {
				return nil, err
			}
			return s.d.Issues.Comment(ctx, u, id, in.Message)
		}))
		post("/issue/{id:[0-9]+}/{status:open|resolved}", 200, s.issueAct(func(ctx context.Context, u *store.User, id string, r *http.Request) (*issues.IssueThread, error) {
			return s.d.Issues.SetResolved(ctx, u, id, chiParam(r, "status") == "resolved")
		}))
		del("/issue/{id:[0-9]+}", func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
			id, err := s.ref(ctx, store.SeerrIssue, r)
			if err != nil {
				return nil, err
			}
			return nil, issueErr(s.d.Issues.Delete(ctx, u, id))
		})

		for app, t := range map[string]string{"radarr": "movie", "sonarr": "tv"} {
			get("/service/"+app, s.serviceList(t))
			get("/service/"+app+"/{id:[0-9]+}", s.serviceDetail(t))
		}
		get("/service/sonarr/lookup/{id:[0-9]+}", func(context.Context, *store.User, *http.Request) (any, error) { return []any{}, nil })
	})
}

// ---- plumbing --------------------------------------------------------------------------------

// seerrSession hands Seerr's cookie to the normal session check as a bearer token. The web app's own cookie is
// ignored here: these routes only know people who signed in through them.
func seerrSession(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := r.Cookie(seerrCookie)
		r = r.Clone(r.Context())
		r.Header.Del("Cookie")
		if err == nil && r.Header.Get("Authorization") == "" {
			r.Header.Set("Authorization", "Bearer "+c.Value)
		}
		next.ServeHTTP(w, r)
	})
}

// renewCookie sends the cookie again when its session was extended.
func (s seerrAPI) renewCookie(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if sess := sessionFrom(r.Context()); sess != nil && sess.Renewed {
			token, _ := requestToken(r)
			s.setCookie(w, r, token, int(s.d.Auth.SessionTTL().Seconds()))
		}
		next.ServeHTTP(w, r)
	})
}

func (s seerrAPI) setCookie(w http.ResponseWriter, r *http.Request, token string, maxAge int) {
	http.SetCookie(w, &http.Cookie{
		Name: seerrCookie, Value: token, Path: "/seerr", HttpOnly: true, SameSite: http.SameSiteLaxMode,
		Secure: cookieSecure(s.d.SecureCookies, r.Header.Get("X-Forwarded-Proto"), r.TLS != nil), MaxAge: maxAge,
	})
}

func seerrWrite(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// seerrFail answers an error in Seerr's form, {"message": ...}. Details of a server-side failure are for admins.
func seerrFail(w http.ResponseWriter, r *http.Request, err error) {
	status, msg := http.StatusInternalServerError, "internal error"
	var em *huma.ErrorModel
	if errors.As(err, &em) {
		status, msg = em.Status, em.Detail
	}
	if status >= 500 {
		slog.Warn("seerr api: request failed", "path", r.URL.Path, "status", status, "err", err)
		if u := userFrom(r.Context()); em == nil || u == nil || !u.IsAdmin() {
			msg = "internal error"
		}
	}
	if errors.Is(err, requests.ErrQuota) || strings.Contains(msg, requests.ErrQuota.Error()) {
		msg = "Quota exceeded: " + msg // clients look for the word
	}
	seerrWrite(w, status, seerr.Obj{"message": msg})
}

// handle runs h for the signed-in person. Seerr answers 403, not 401, without a session.
func (s seerrAPI) handle(status int, h seerrHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		u := userFrom(r.Context())
		if u == nil {
			seerrWrite(w, http.StatusForbidden, seerr.Obj{"message": "You do not have permission to access this endpoint"})
			return
		}
		v, err := h(r.Context(), u, r)
		if err != nil {
			seerrFail(w, r, err)
			return
		}
		if status == http.StatusNoContent {
			w.WriteHeader(status)
			return
		}
		seerrWrite(w, status, v)
	}
}

func seerrBody(r *http.Request, out any) error {
	if err := json.NewDecoder(io.LimitReader(r.Body, 64<<10)).Decode(out); err != nil {
		return fail(400, "invalid_request", "invalid request body")
	}
	return nil
}

func optsOf(u *store.User) media.Opts { return media.Opts{Language: u.Language, Region: u.Region} }

func atoi(s string) int { n, _ := strconv.Atoi(s); return n }

func pageOf(r *http.Request) int { return min(max(atoi(r.URL.Query().Get("page")), 1), 500) }

// takeSkip reads Seerr's paging.
func takeSkip(r *http.Request, most int) (take, skip int) {
	q := r.URL.Query()
	if take = atoi(q.Get("take")); take <= 0 {
		take = 10
	}
	return min(take, most), max(atoi(q.Get("skip")), 0)
}

func seerrPage(take, skip, total int, results []any) seerr.Obj {
	return seerr.Obj{"pageInfo": seerr.Obj{"pages": (total + take - 1) / take, "pageSize": take, "results": total, "page": skip/take + 1}, "results": results}
}

// ref is our id behind the {id} of the path.
func (s seerrAPI) ref(ctx context.Context, kind string, r *http.Request) (string, error) {
	n, err := strconv.ParseInt(chiParam(r, "id"), 10, 64)
	if err != nil {
		return "", fail(404, "not_found", "not found")
	}
	ref, err := s.d.Store.SeerrRef(ctx, kind, n)
	if errors.Is(err, store.ErrNotFound) {
		return "", fail(404, "not_found", "not found")
	}
	return ref, err
}

// ---- sign-in and people --------------------------------------------------------------------------

func seerrDevice(r *http.Request) auth.Device {
	name, _, _ := strings.Cut(r.UserAgent(), "/")
	if name = strings.TrimSpace(name); name == "" {
		name = "Seerr client"
	}
	if len(name) > 64 {
		name = name[:64]
	}
	return auth.Device{Platform: "web", Name: name}
}

func (s seerrAPI) login(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Username string `json:"username"`
		Email    string `json:"email"` // /auth/local
		Password string `json:"password"`
	}
	if err := seerrBody(r, &in); err != nil {
		seerrFail(w, r, err)
		return
	}
	if in.Username == "" {
		in.Username = in.Email
	}
	if in.Username == "" || len(in.Username) > 256 || len(in.Password) > 512 {
		seerrFail(w, r, fail(400, "invalid_request", "username and password are required"))
		return
	}
	token, u, err := signIn(r.Context(), s.d, in.Username, in.Password, r.UserAgent(), seerrDevice(r))
	s.welcome(w, r, token, u, err)
}

// welcome ends a sign-in: the session cookie and the person, or the error.
func (s seerrAPI) welcome(w http.ResponseWriter, r *http.Request, token string, u *store.User, err error) {
	var me any
	if err == nil {
		me, err = s.me(r.Context(), u)
	}
	if err != nil {
		seerrFail(w, r, err)
		return
	}
	s.setCookie(w, r, token, int(s.d.Auth.SessionTTL().Seconds()))
	seerrWrite(w, 200, me)
}

func (s seerrAPI) logout(w http.ResponseWriter, r *http.Request) {
	if sess := sessionFrom(r.Context()); sess != nil {
		if err := s.d.Store.DeleteSession(r.Context(), sess.ID); err != nil {
			seerrFail(w, r, err)
			return
		}
	}
	s.setCookie(w, r, "", -1)
	seerrWrite(w, 200, seerr.Obj{"status": "ok"})
}

func (s seerrAPI) quickConnectStart(w http.ResponseWriter, r *http.Request) {
	qc, err := s.d.Auth.StartQuickConnect(r.Context())
	if err != nil {
		slog.Warn("seerr api: Quick Connect", "err", err)
		seerrWrite(w, 500, seerr.Obj{"message": "Failed to initiate quick connect."})
		return
	}
	seerrWrite(w, 200, seerr.Obj{"code": qc.Code, "secret": qc.Secret})
}

func (s seerrAPI) quickConnectCheck(w http.ResponseWriter, r *http.Request) {
	secret := r.URL.Query().Get("secret")
	if secret == "" || len(secret) > 256 {
		seerrWrite(w, 400, seerr.Obj{"message": "Invalid secret format"})
		return
	}
	qc, err := s.d.Auth.QuickConnectState(r.Context(), secret)
	if err != nil {
		status := 500
		if jellyfin.IsNotFound(err) {
			status = 404
		}
		seerrWrite(w, status, seerr.Obj{"message": "Failed to check Quick Connect status"})
		return
	}
	seerrWrite(w, 200, seerr.Obj{"authenticated": qc.Authenticated})
}

func (s seerrAPI) quickConnectLogin(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Secret string `json:"secret"`
	}
	if err := seerrBody(r, &in); err != nil || in.Secret == "" || len(in.Secret) > 256 {
		seerrWrite(w, 400, seerr.Obj{"message": "Secret required"})
		return
	}
	token, u, err := s.d.Auth.LoginQuickConnect(r.Context(), in.Secret, r.UserAgent(), seerrDevice(r))
	switch {
	case errors.Is(err, jellyfin.ErrInvalidCredentials):
		err = fail(401, "invalid_credentials", "Jellyfin did not approve this Quick Connect sign-in")
	case errors.Is(err, auth.ErrNotConfigured):
		err = fail(503, "not_set_up", "Tipsarr is not set up yet")
	case err != nil:
		slog.Warn("seerr api: Quick Connect sign-in", "err", err)
		err = fail(503, "signin_unavailable", "sign-in is temporarily unavailable")
	}
	s.welcome(w, r, token, u, err)
}

func (s seerrAPI) publicSettings(w http.ResponseWriter, r *http.Request) {
	host, _ := s.d.Store.GetSetting(r.Context(), media.SettingJellyfinPublicURL)
	seerrWrite(w, 200, seerr.Obj{
		"initialized": true, "applicationTitle": "Tipsarr", "applicationUrl": "", "jellyfinExternalHost": host,
		"hideAvailable": false, "hideBlocklisted": false, "hideRequested": false, "localLogin": false, "mediaServerLogin": true,
		// one Radarr and one Sonarr: 4K is a quality profile here, not a second request
		"movie4kEnabled": false, "series4kEnabled": false,
		"discoverRegion": "", "streamingRegion": "", "originalLanguage": "", "mediaServerType": 2, "partialRequestsEnabled": true,
		"enableSpecialEpisodes": false, "cacheImages": false, "vapidPublic": "", "enablePushRegistration": false, "locale": "en",
		"emailEnabled": false, "newPlexLogin": true, "youtubeUrl": "", "versionCheck": false, "plexClientIdentifier": "",
	})
}

// seerrPerms is the person's mask as Seerr clients read it: a 32-bit number, without the separate 4K requests, and
// with the right to see what was recently added (the library is open to everyone here).
func seerrPerms(u *store.User) int64 {
	if u.IsAdmin() {
		return int64(perms.Admin)
	}
	const uhd = perms.Request4K | perms.Request4KMovie | perms.Request4KTV
	return int64((u.Mask() &^ (uhd | perms.SearchAdult)) | perms.RecentView)
}

func (s seerrAPI) me(ctx context.Context, u *store.User) (any, error) {
	users, err := s.people(ctx, []string{u.ID})
	if err != nil {
		return nil, err
	}
	o := users.view(u.ID, u.Name)
	o["permissions"], o["jellyfinUserId"] = seerrPerms(u), u.ID
	o["settings"] = seerr.Obj{"locale": media.LanguageCode(u.Language), "discoverRegion": u.Region, "streamingRegion": u.Region, "originalLanguage": ""}
	return o, nil
}

// seerrPeople is what it takes to show accounts to a Seerr client: their numbers and when they were created.
type seerrPeople struct {
	nums    map[string]int64
	created map[string]int64
}

func (s seerrAPI) people(ctx context.Context, ids []string) (seerrPeople, error) {
	p := seerrPeople{created: map[string]int64{}}
	var err error
	if p.nums, err = s.d.Store.SeerrNums(ctx, store.SeerrUser, ids); err != nil {
		return p, err
	}
	users, err := s.d.Store.ListUsers(ctx)
	for _, u := range users {
		p.created[u.ID] = u.CreatedAt
	}
	return p, err
}

func (p seerrPeople) view(id, name string) seerr.Obj {
	created := seerr.Time(p.created[id])
	return seerr.Obj{"id": p.nums[id], "displayName": name, "username": name, "jellyfinUsername": name, "email": "", "avatar": "", "userType": 3,
		"createdAt": created, "updatedAt": created}
}

// person loads the account {id} names: oneself, or anyone for people who manage users.
func (s seerrAPI) person(ctx context.Context, u *store.User, r *http.Request) (*store.User, error) {
	id, err := s.ref(ctx, store.SeerrUser, r)
	if err != nil {
		return nil, err
	}
	if id == u.ID {
		return u, nil
	}
	if !u.Can(perms.ManageUsers) {
		return nil, fail(403, "permission_required", "you do not have permission to do this")
	}
	p, err := s.d.Store.GetUser(ctx, id)
	return p, reqErr(err)
}

func (s seerrAPI) user(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	p, err := s.person(ctx, u, r)
	if err != nil {
		return nil, err
	}
	return s.me(ctx, p)
}

func (s seerrAPI) quota(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	p, err := s.person(ctx, u, r)
	if err != nil {
		return nil, err
	}
	return s.d.Requests.Quota(ctx, p) // the same fields as Seerr's
}

// ---- titles ------------------------------------------------------------------------------------

func (s seerrAPI) raw(ctx context.Context, u *store.User, path string, q url.Values, detail bool) (any, error) {
	v, err := s.d.Media.Raw(ctx, optsOf(u), path, q, detail)
	return v, mediaErr(err)
}

// tmdbRaw serves a TMDB resource with only its keys renamed (or not even that, when Seerr leaves them).
func (s seerrAPI) tmdbRaw(path string, untouched bool) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		v, err := s.raw(ctx, u, strings.Replace(path, "{id}", chiParam(r, "id"), 1), nil, true)
		if err != nil || untouched {
			return v, err
		}
		return seerr.Camel(v), nil
	}
}

// tmdbList serves a page of titles. mediaType is for lists whose entries do not say theirs.
func (s seerrAPI) tmdbList(path, mediaType string, query func(r *http.Request) url.Values) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		q := url.Values{}
		if query != nil {
			q = query(r)
		}
		page := pageOf(r)
		q.Set("page", strconv.Itoa(page))
		v, err := s.raw(ctx, u, strings.Replace(path, "{id}", chiParam(r, "id"), 1), q, false)
		if err != nil {
			return nil, err
		}
		m, _ := v.(seerr.Obj)
		results, _ := m["results"].([]any)
		out := s.titles(ctx, results, mediaType)
		return seerr.Obj{"page": page, "totalPages": seerr.Int(m["total_pages"]), "totalResults": seerr.Int(m["total_results"]), "results": out}, nil
	}
}

// discover serves a discover page. filter is the TMDB filter the path's {value} is for; from the date filter that
// starts today.
func (s seerrAPI) discover(mediaType, filter, from string) seerrHandler {
	return s.tmdbList("/discover/"+mediaType, mediaType, func(r *http.Request) url.Values {
		q := seerr.DiscoverQuery(r.URL.Query())
		if filter != "" {
			q.Set(filter, chiParam(r, "value"))
		}
		if from != "" {
			q.Set(from, time.Now().UTC().Format(time.DateOnly))
		}
		return q
	})
}

func (s seerrAPI) search(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	query := strings.TrimSpace(r.URL.Query().Get("query"))
	if query == "" || len(query) > 200 {
		return nil, fail(400, "invalid_request", "query is required (at most 200 characters)")
	}
	return s.tmdbList("/search/multi", "", func(*http.Request) url.Values {
		return url.Values{"query": {query}, "include_adult": {"false"}}
	})(ctx, u, r)
}

// titles renames a TMDB list for Seerr and adds mediaInfo to what is in the library or requested.
func (s seerrAPI) titles(ctx context.Context, raw []any, mediaType string) []any {
	out := make([]any, 0, len(raw))
	var items []media.Item
	for _, e := range raw {
		o, ok := seerr.Camel(e).(seerr.Obj)
		if !ok {
			continue
		}
		t, _ := o["mediaType"].(string)
		if t == "" {
			t = mediaType
			o["mediaType"] = t
		}
		if t == "movie" || t == "tv" {
			items = append(items, media.Item{Type: t, TMDBID: seerr.Int(o["id"]), Availability: media.AvailabilityNone})
		}
		out = append(out, o)
	}
	info := s.infos(ctx, items)
	for _, e := range out {
		o := e.(seerr.Obj)
		t, _ := o["mediaType"].(string)
		if mi := info[seerr.MediaID(t, seerr.Int(o["id"]))]; mi != nil && (t == "movie" || t == "tv") {
			o["mediaInfo"] = mi
		}
	}
	return out
}

// infos is the mediaInfo of the titles Tipsarr knows something about, by media id.
func (s seerrAPI) infos(ctx context.Context, items []media.Item) map[int]seerr.Obj {
	out := map[int]seerr.Obj{}
	s.d.Media.Annotate(ctx, items)
	for _, it := range items {
		if st := seerr.ItemStatus(it); st != seerr.MediaUnknown {
			out[seerr.MediaID(it.Type, it.TMDBID)] = mediaInfo(it.Type, it.TMDBID, st)
		}
	}
	return out
}

func mediaInfo(mediaType string, tmdbID, status int) seerr.Obj {
	return seerr.Obj{"id": seerr.MediaID(mediaType, tmdbID), "mediaType": mediaType, "tmdbId": tmdbID, "status": status, "status4k": seerr.MediaUnknown,
		"downloadStatus": []any{}, "downloadStatus4k": []any{}, "requests": []any{}, "seasons": []any{}}
}

func (s seerrAPI) details(mediaType string) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		id := atoi(chiParam(r, "id"))
		v, err := s.raw(ctx, u, "/"+mediaType+"/"+strconv.Itoa(id), url.Values{"append_to_response": {seerr.DetailAppend(mediaType)}}, true)
		if err != nil {
			return nil, err
		}
		raw, _ := v.(seerr.Obj)
		out := seerr.Details(raw)
		out["mediaType"] = mediaType

		o := optsOf(u)
		o.Seasons = true
		d, err := s.d.Media.Detail(ctx, o, mediaType, id)
		if err != nil {
			return nil, mediaErr(err)
		}
		item := d.Item // Annotate clears a show's request status while some of its seasons can still be asked for
		s.d.Requests.Annotate(ctx, d)
		out["overview"] = d.Overview // English when TMDB has no translation

		status := seerr.ItemStatus(item)
		if d.Availability == media.AvailabilityAvailable {
			status = seerr.MediaAvailable // the detail knows a complete show from a partial one
		} else if status == seerr.MediaUnknown && d.Monitored {
			status = seerr.MediaProcessing
		}
		seasonInfo := []any{}
		if mediaType == "tv" {
			// Tipsarr's seasons, not TMDB's: requests are made in this numbering (Sonarr's)
			seasons := []any{}
			for _, sn := range d.Seasons {
				if sn.Number <= 0 {
					continue
				}
				seasons = append(seasons, seerr.Obj{"id": sn.Number, "seasonNumber": sn.Number, "name": sn.Name, "episodeCount": sn.EpisodeCount, "airDate": sn.AirDate, "posterPath": sn.PosterPath})
				if st := seerr.SeasonStatus(sn, item.RequestStatus); st != seerr.MediaUnknown {
					seasonInfo = append(seasonInfo, seerr.Obj{"id": sn.Number, "seasonNumber": sn.Number, "status": st, "status4k": seerr.MediaUnknown})
					if status == seerr.MediaUnknown {
						status = seerr.MediaProcessing
					}
				}
			}
			out["seasons"], out["numberOfSeasons"] = seasons, len(seasons)
		}

		list, err := s.d.Requests.List(ctx, u, requests.ListParams{MediaType: mediaType, TMDBID: id, Take: 50})
		if err != nil {
			return nil, err
		}
		if status != seerr.MediaUnknown || len(list.Items) > 0 {
			info := mediaInfo(mediaType, id, status)
			info["seasons"], info["tvdbId"], info["imdbId"] = seasonInfo, d.TVDBID, d.IMDbID
			if d.JellyfinItemID != "" {
				info["jellyfinMediaId"] = d.JellyfinItemID
			}
			if d.WatchURL != "" {
				info["mediaUrl"] = d.WatchURL
			}
			reqs, err := s.requestViews(ctx, list.Items)
			if err != nil {
				return nil, err
			}
			downloads := []any{}
			for i, v := range list.Items {
				downloads = append(downloads, downloadsOf(v)...)
				delete(reqs[i].(seerr.Obj), "media") // it is the parent
			}
			info["requests"], info["downloadStatus"] = reqs, downloads
			out["mediaInfo"] = info
		}
		if s.d.Marks != nil {
			f, _ := s.d.Marks.Flags(ctx, u, mediaType, id)
			out["onUserWatchlist"] = f.Watchlisted
		}
		return out, nil
	}
}

func (s seerrAPI) credits(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	v, err := s.raw(ctx, u, "/person/"+chiParam(r, "id")+"/combined_credits", nil, true)
	if err != nil {
		return nil, err
	}
	m, _ := v.(seerr.Obj)
	cast, _ := m["cast"].([]any)
	crew, _ := m["crew"].([]any)
	return seerr.Obj{"id": atoi(chiParam(r, "id")), "cast": s.titles(ctx, cast, ""), "crew": s.titles(ctx, crew, "")}, nil
}

func (s seerrAPI) collection(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	v, err := s.raw(ctx, u, "/collection/"+chiParam(r, "id"), nil, true)
	if err != nil {
		return nil, err
	}
	m, _ := v.(seerr.Obj)
	parts, _ := m["parts"].([]any)
	delete(m, "parts")
	out, _ := seerr.Camel(m).(seerr.Obj)
	if out == nil {
		out = seerr.Obj{}
	}
	out["parts"] = s.titles(ctx, parts, "movie")
	return out, nil
}

// genreSlider lists the genres with a few backdrops of their popular titles.
func (s seerrAPI) genreSlider(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	t := chiParam(r, "type")
	genres, err := s.d.Media.Genres(ctx, optsOf(u), t)
	if err != nil {
		return nil, mediaErr(err)
	}
	out := make([]any, len(genres))
	sem := make(chan struct{}, 6)
	var wg sync.WaitGroup
	for i, g := range genres {
		wg.Add(1)
		sem <- struct{}{}
		go func() {
			defer wg.Done()
			defer func() { <-sem }()
			backdrops := []string{}
			if l, err := s.d.Media.Discover(ctx, optsOf(u), t, g.ID, 0, 1); err == nil {
				for _, it := range l.Items {
					if it.BackdropPath != "" && len(backdrops) < 5 {
						backdrops = append(backdrops, it.BackdropPath)
					}
				}
			}
			out[i] = seerr.Obj{"id": g.ID, "name": g.Name, "backdrops": backdrops}
		}()
	}
	wg.Wait()
	return out, nil
}

// recentlyAdded serves GET /media: the library, newest first (the only use clients have for it).
func (s seerrAPI) recentlyAdded(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	take, skip := takeSkip(r, 100)
	rows, total, err := s.d.Store.ListLibrary(ctx, store.LibraryFilter{UserID: u.ID, Sort: "added", Desc: true, Offset: skip, Limit: take})
	if err != nil {
		return nil, err
	}
	out := []any{}
	for _, l := range rows {
		o := mediaInfo(l.MediaType, int(l.TMDBID), seerr.MediaAvailable)
		o["title"], o["jellyfinMediaId"], o["mediaAddedAt"], o["createdAt"] = l.Title, l.JellyfinID, seerr.Time(l.AddedAt), seerr.Time(l.AddedAt)
		out = append(out, o)
	}
	return seerrPage(take, skip, total, out), nil
}

func (s seerrAPI) watchlist(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	items, err := s.d.Marks.List(ctx, u, store.MarkWatchlist)
	if err != nil {
		return nil, err
	}
	const size = 20
	page, total := pageOf(r), len(items)
	items = items[min((page-1)*size, total):min(page*size, total)]
	info := s.infos(ctx, items)
	out := []any{}
	for _, it := range items {
		o := seerr.Obj{"id": it.TMDBID, "tmdbId": it.TMDBID, "mediaType": it.Type, "title": it.Title, "posterPath": it.PosterPath}
		if mi := info[seerr.MediaID(it.Type, it.TMDBID)]; mi != nil {
			o["mediaInfo"] = mi
		}
		out = append(out, o)
	}
	return seerr.Obj{"page": page, "totalPages": (total + size - 1) / size, "totalResults": total, "results": out}, nil
}

func (s seerrAPI) watchlistAdd(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	var in struct {
		TMDBID    int    `json:"tmdbId"`
		MediaType string `json:"mediaType"`
	}
	if err := seerrBody(r, &in); err != nil {
		return nil, err
	}
	if in.TMDBID <= 0 || (in.MediaType != "movie" && in.MediaType != "tv") {
		return nil, fail(400, "invalid_request", "tmdbId and mediaType (movie or tv) are required")
	}
	if err := s.d.Marks.Add(ctx, u, store.MarkWatchlist, in.MediaType, in.TMDBID); err != nil {
		return nil, mediaErr(err)
	}
	return seerr.Obj{"id": seerr.MediaID(in.MediaType, in.TMDBID), "tmdbId": in.TMDBID, "mediaType": in.MediaType}, nil
}

func (s seerrAPI) watchlistRemove(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	types := []string{"movie", "tv"} // older clients do not say which
	if t := r.URL.Query().Get("mediaType"); t == "movie" || t == "tv" {
		types = []string{t}
	}
	for _, t := range types {
		if err := s.d.Marks.Remove(ctx, u, store.MarkWatchlist, t, atoi(chiParam(r, "id"))); err != nil {
			return nil, err
		}
	}
	return nil, nil
}

// ---- requests ----------------------------------------------------------------------------------

// downloadsOf is what is downloading for a request. Tipsarr only knows the percentage: the sizes are out of 100.
func downloadsOf(v requests.View) []any {
	if v.Stage != "downloading" || v.Progress == nil {
		return []any{}
	}
	eta := time.Duration(v.Progress.ETASeconds) * time.Second
	o := seerr.Obj{"mediaType": v.Type, "title": v.Title, "downloadId": v.ID, "status": "downloading", "size": 100, "sizeLeft": 100 - v.Progress.Percent}
	if eta > 0 {
		o["timeLeft"] = time.Unix(0, 0).UTC().Add(eta % (24 * time.Hour)).Format("15:04:05")
		if days := int(eta / (24 * time.Hour)); days > 0 {
			o["timeLeft"] = strconv.Itoa(days) + "." + o["timeLeft"].(string)
		}
		o["estimatedCompletionTime"] = seerr.Time(time.Now().Add(eta).Unix())
	}
	return []any{o}
}

func (s seerrAPI) requestViews(ctx context.Context, views []requests.View) ([]any, error) {
	var ids, people []string
	items := make([]media.Item, 0, len(views))
	for _, v := range views {
		ids, people = append(ids, v.ID), append(people, v.RequestedBy.ID)
		if v.DecidedBy != nil {
			people = append(people, v.DecidedBy.ID)
		}
		items = append(items, media.Item{Type: v.Type, TMDBID: v.TMDBID, Availability: media.AvailabilityNone})
	}
	nums, err := s.d.Store.SeerrNums(ctx, store.SeerrRequest, ids)
	if err != nil {
		return nil, err
	}
	users, err := s.people(ctx, people)
	if err != nil {
		return nil, err
	}
	info := s.infos(ctx, items)
	out := make([]any, 0, len(views))
	for _, v := range views {
		status := seerr.RequestStatus(v.Status)
		seasons := []any{}
		for _, n := range v.Seasons {
			seasons = append(seasons, seerr.Obj{"id": n, "seasonNumber": n, "status": status, "createdAt": seerr.Time(v.CreatedAt), "updatedAt": seerr.Time(v.UpdatedAt)})
		}
		m := info[seerr.MediaID(v.Type, v.TMDBID)]
		if m == nil {
			m = mediaInfo(v.Type, v.TMDBID, seerr.MediaUnknown)
		}
		m["downloadStatus"], m["title"], m["posterPath"], m["releaseDate"] = downloadsOf(v), v.Title, v.PosterPath, v.ReleaseDate
		o := seerr.Obj{"id": nums[v.ID], "status": status, "type": v.Type, "is4k": false, "createdAt": seerr.Time(v.CreatedAt), "updatedAt": seerr.Time(v.UpdatedAt),
			"seasons": seasons, "seasonCount": len(seasons), "isAutoRequest": false, "media": m, "requestedBy": nil, "modifiedBy": nil}
		if v.RequestedBy.ID != "" { // imported from Radarr/Sonarr: nobody asked
			o["requestedBy"] = users.view(v.RequestedBy.ID, v.RequestedBy.Name)
		}
		if v.DecidedBy != nil {
			o["modifiedBy"] = users.view(v.DecidedBy.ID, v.DecidedBy.Name)
		}
		if v.QualityProfileID > 0 {
			o["profileId"] = v.QualityProfileID
		}
		if v.RootFolder != "" {
			o["rootFolder"] = v.RootFolder
		}
		out = append(out, o)
	}
	return out, nil
}

func (s seerrAPI) requestList(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	take, skip := takeSkip(r, 100)
	p := requests.ListParams{Filter: "all", Take: take, Skip: skip}
	switch f := r.URL.Query().Get("filter"); f {
	case "pending", "failed":
		p.Filter = f
	case "approved", "processing", "unavailable":
		p.Filter = "approved"
	case "available", "completed":
		p.Filter = "available"
	case "deleted":
		return seerrPage(take, skip, 0, []any{}), nil
	}
	if by := r.URL.Query().Get("requestedBy"); by != "" {
		id, err := s.d.Store.SeerrRef(ctx, store.SeerrUser, int64(atoi(by)))
		if errors.Is(err, store.ErrNotFound) {
			return seerrPage(take, skip, 0, []any{}), nil
		}
		if err != nil {
			return nil, err
		}
		p.User = id
	}
	res, err := s.d.Requests.List(ctx, u, p)
	if err != nil {
		return nil, err
	}
	views, err := s.requestViews(ctx, res.Items)
	if err != nil {
		return nil, err
	}
	return seerrPage(take, skip, res.Total, views), nil
}

func (s seerrAPI) requestCount(ctx context.Context, u *store.User, _ *http.Request) (any, error) {
	c, err := s.d.Requests.Counts(ctx, u)
	if err != nil {
		return nil, err
	}
	movies, err := s.d.Requests.List(ctx, u, requests.ListParams{MediaType: "movie", Take: 1})
	if err != nil {
		return nil, err
	}
	total := 0
	for _, n := range c {
		total += n
	}
	return seerr.Obj{"total": total, "movie": movies.Total, "tv": total - movies.Total, "pending": c[store.StatusPending], "approved": c[store.StatusApproved],
		"declined": c[store.StatusDeclined], "processing": c[store.StatusApproved], "available": c[store.StatusAvailable], "completed": c[store.StatusAvailable]}, nil
}

func (s seerrAPI) requestCreate(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	var in struct {
		MediaID    int             `json:"mediaId"` // a TMDB id, despite the name
		MediaType  string          `json:"mediaType"`
		Seasons    json.RawMessage `json:"seasons"` // "all" or a list of numbers
		Is4K       bool            `json:"is4k"`
		ProfileID  *int            `json:"profileId"`
		RootFolder string          `json:"rootFolder"`
	}
	if err := seerrBody(r, &in); err != nil {
		return nil, err
	}
	if in.Is4K {
		return nil, fail(403, "4k_not_allowed", "Tipsarr has no separate 4K requests: pick a 4K quality profile instead")
	}
	p := requests.CreateParams{Type: in.MediaType, TMDBID: in.MediaID}
	if raw := string(in.Seasons); in.MediaType == "tv" && raw != "" && raw != "null" && raw != `"all"` {
		if json.Unmarshal(in.Seasons, &p.Seasons) != nil || len(p.Seasons) == 0 { // an empty list would mean every season
			return nil, fail(400, "invalid_request", `seasons must be "all" or a list of season numbers`)
		}
	}
	if in.ProfileID != nil && *in.ProfileID <= 0 {
		in.ProfileID = nil
	}
	if in.RootFolder != "" && u.Can(perms.RequestAdvanced) {
		// Clients send the folder they show even when nobody chose it. The default must stay "not chosen", or the
		// folders per genre and for anime would never apply.
		if o, err := requestOptions(ctx, s.d, u, in.MediaType); err == nil && o.RootFolder == in.RootFolder {
			in.RootFolder = ""
		}
	}
	if in.ProfileID != nil || in.RootFolder != "" {
		p.Overrides = &requests.Overrides{ProfileID: in.ProfileID, RootFolder: in.RootFolder}
	}
	v, err := s.d.Requests.Create(ctx, u, p)
	return s.requestView(ctx, v, err)
}

func (s seerrAPI) requestView(ctx context.Context, v *requests.View, err error) (any, error) {
	if err != nil {
		return nil, reqErr(err)
	}
	out, err := s.requestViews(ctx, []requests.View{*v})
	if err != nil {
		return nil, err
	}
	return out[0], nil
}

func (s seerrAPI) requestAct(act func(ctx context.Context, u *store.User, id string) (*requests.View, error)) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		id, err := s.ref(ctx, store.SeerrRequest, r)
		if err != nil {
			return nil, err
		}
		v, err := act(ctx, u, id)
		return s.requestView(ctx, v, err)
	}
}

// ---- issues --------------------------------------------------------------------------------------

func (s seerrAPI) issueView(ctx context.Context, t *issues.IssueThread) (any, error) {
	people, comments := []string{t.CreatedBy.ID}, []string{}
	if t.ResolvedBy != nil {
		people = append(people, t.ResolvedBy.ID)
	}
	for _, c := range t.Comments {
		people, comments = append(people, c.User.ID), append(comments, c.ID)
	}
	users, err := s.people(ctx, people)
	if err != nil {
		return nil, err
	}
	cnums, err := s.d.Store.SeerrNums(ctx, store.SeerrComment, comments)
	if err != nil {
		return nil, err
	}
	nums, err := s.d.Store.SeerrNums(ctx, store.SeerrIssue, []string{t.ID})
	if err != nil {
		return nil, err
	}
	kind := len(seerr.IssueKinds)
	for i, k := range seerr.IssueKinds {
		if k == t.Kind {
			kind = i + 1
		}
	}
	m := mediaInfo(t.Type, t.TMDBID, seerr.MediaAvailable)
	m["title"], m["posterPath"] = t.Title, t.PosterPath
	o := seerr.Obj{"id": nums[t.ID], "issueType": kind, "status": 1, "problemSeason": t.Season, "problemEpisode": t.Episode, "media": m,
		"createdBy": users.view(t.CreatedBy.ID, t.CreatedBy.Name), "modifiedBy": nil, "createdAt": seerr.Time(t.CreatedAt), "updatedAt": seerr.Time(t.UpdatedAt)}
	if t.Status == store.IssueResolved {
		o["status"] = 2
	}
	if t.ResolvedBy != nil {
		o["modifiedBy"] = users.view(t.ResolvedBy.ID, t.ResolvedBy.Name)
	}
	cs := []any{}
	for _, c := range t.Comments {
		cs = append(cs, seerr.Obj{"id": cnums[c.ID], "user": users.view(c.User.ID, c.User.Name), "message": c.Message, "createdAt": seerr.Time(c.CreatedAt), "updatedAt": seerr.Time(c.CreatedAt)})
	}
	o["comments"] = cs
	return o, nil
}

func (s seerrAPI) issueList(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	take, skip := takeSkip(r, 50)
	filter := r.URL.Query().Get("filter")
	if filter == "" {
		filter = "open"
	}
	res, err := s.d.Issues.List(ctx, u, issues.ListParams{Filter: filter, Take: take, Skip: skip})
	if err != nil {
		return nil, issueErr(err)
	}
	out := []any{}
	for _, i := range res.Items {
		t, err := s.d.Issues.Get(ctx, u, i.ID) // Seerr's list carries the comments
		if errors.Is(err, store.ErrNotFound) {
			continue // deleted meanwhile
		}
		if err != nil {
			return nil, err
		}
		v, err := s.issueView(ctx, t)
		if err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return seerrPage(take, skip, res.Total, out), nil
}

func (s seerrAPI) issueCount(ctx context.Context, u *store.User, _ *http.Request) (any, error) {
	open, resolved, err := s.d.Issues.Counts(ctx, u)
	if err != nil {
		return nil, err
	}
	kinds, err := s.d.Issues.KindCounts(ctx, u)
	return seerr.Obj{"total": open + resolved, "open": open, "closed": resolved,
		"video": kinds["video"], "audio": kinds["audio"], "subtitles": kinds["subtitles"], "others": kinds["other"]}, err
}

func (s seerrAPI) issueCreate(ctx context.Context, u *store.User, r *http.Request) (any, error) {
	var in struct {
		IssueType      int    `json:"issueType"`
		Message        string `json:"message"`
		MediaID        int    `json:"mediaId"`
		ProblemSeason  int    `json:"problemSeason"`
		ProblemEpisode int    `json:"problemEpisode"`
	}
	if err := seerrBody(r, &in); err != nil {
		return nil, err
	}
	if in.IssueType < 1 || in.IssueType > len(seerr.IssueKinds) || in.MediaID <= 0 {
		return nil, fail(400, "invalid_request", "issueType (1 to 4) and mediaId are required")
	}
	t, id := seerr.ParseMediaID(in.MediaID)
	v, err := s.d.Issues.Create(ctx, u, issues.CreateParams{Type: t, TMDBID: id, Kind: seerr.IssueKinds[in.IssueType-1], Season: in.ProblemSeason, Episode: in.ProblemEpisode, Message: in.Message})
	if err != nil {
		return nil, issueErr(err)
	}
	return s.issueView(ctx, v)
}

func (s seerrAPI) issueAct(act func(ctx context.Context, u *store.User, id string, r *http.Request) (*issues.IssueThread, error)) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		id, err := s.ref(ctx, store.SeerrIssue, r)
		if err != nil {
			return nil, err
		}
		v, err := act(ctx, u, id, r)
		if err != nil {
			return nil, issueErr(err)
		}
		return s.issueView(ctx, v)
	}
}

// ---- Radarr / Sonarr ------------------------------------------------------------------------------

func serviceServer(o *requests.Options) seerr.Obj {
	return seerr.Obj{"id": 0, "name": o.InstanceName, "is4k": false, "isDefault": true, "activeProfileId": o.ProfileID, "activeDirectory": o.RootFolder, "activeTags": []any{}}
}

// serviceList names the default instance, the one requests go to. Its address and API key are never given.
func (s seerrAPI) serviceList(mediaType string) seerrHandler {
	return func(ctx context.Context, u *store.User, _ *http.Request) (any, error) {
		o, err := requestOptions(ctx, s.d, u, mediaType)
		var em *huma.ErrorModel
		if errors.As(err, &em) && em.Status == http.StatusConflict {
			return []any{}, nil // none configured
		}
		if err != nil {
			return nil, err
		}
		return []any{serviceServer(o)}, nil
	}
}

func (s seerrAPI) serviceDetail(mediaType string) seerrHandler {
	return func(ctx context.Context, u *store.User, r *http.Request) (any, error) {
		if atoi(chiParam(r, "id")) != 0 {
			return nil, fail(404, "not_found", "not found")
		}
		o, err := requestOptions(ctx, s.d, u, mediaType)
		if err != nil {
			return nil, err
		}
		return seerr.Obj{"server": serviceServer(o), "profiles": o.Profiles, "rootFolders": o.RootFolders, "tags": []any{}}, nil
	}
}
