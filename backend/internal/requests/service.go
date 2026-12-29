// Package requests implements the request lifecycle:
//
//	pending -> approved -> (searching -> downloading ->) available
//	        \-> declined            \-> failed (retry)
//
// Nothing is ever requested automatically: every request comes from a user action.
// While dry-run is on, approving moves a request to "approved" without contacting
// Radarr/Sonarr for writes (the servarr client enforces this).
package requests

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"sort"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/clients/servarr"
	"github.com/Rombond/tipsarr/backend/internal/clients/tvdb"
	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/imdb"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

var (
	ErrAlreadyAvailable = errors.New("already available in the library")
	ErrDuplicate        = errors.New("this title or season already has an active request")
	ErrAlreadyMonitored = errors.New("Radarr/Sonarr already monitors it and will fetch what is missing")
	ErrNoInstance       = errors.New("no Radarr/Sonarr instance is configured for this media type")
	ErrBadState         = errors.New("request is not in a state that allows this")
	ErrForbidden        = errors.New("not allowed")
	ErrInvalid          = errors.New("invalid request")
	ErrServarrFailed    = errors.New("Radarr/Sonarr could not remove it")
	ErrNo4K             = errors.New("this quality profile is 4K and you may not request in 4K")
	ErrServarrDown      = errors.New("Radarr/Sonarr could not be reached to check the quality profile")
)

type Service struct {
	store  *store.Store
	media  *media.Service
	hub    *events.Hub
	notify *notify.Service
	dryRun bool
	// imdb serves the IMDb ratings of episodes (internal/imdb); nil = the feature is off.
	imdb *imdb.Service
	// tvdb lists seasons and episodes from TheTVDB; nil = the feature is off.
	tvdb        *tvdb.Client
	tvdbEnvKey  string
	tvdbRetry   atomic.Int64 // unix time before which a failing TheTVDB is left alone
	tvdbMu      sync.Mutex
	tvdbRefused map[string]time.Time // key -> when to try it again
	// newServarr builds a client for an instance; swapped in tests.
	newServarr func(in *store.ServarrInstance) *servarr.Client

	lib        LibraryRefresher
	live       LiveNotifier // followed requests (Live Activity / ongoing notification); nil = off
	now        func() time.Time
	titleHold  time.Duration
	seasonHold time.Duration

	mu         sync.Mutex
	libGenSeen int64 // library generation CloseFulfilled last checked; -1 = never
	progress   map[string]Progress
	seasons    map[string][]SeasonProgress // shows: per-season completion while in flight
	toAir      map[string]map[int]bool     // shows: seasons that have yet to finish airing, while in flight

	followUps      map[string]*followUp // request id -> library refreshes still due after its download
	followUpDelays []time.Duration
}

func New(s *store.Store, m *media.Service, h *events.Hub, n *notify.Service, dryRun bool) *Service {
	svc := &Service{store: s, media: m, hub: h, notify: n, dryRun: dryRun, progress: map[string]Progress{}, seasons: map[string][]SeasonProgress{}, toAir: map[string]map[int]bool{}, now: time.Now, titleHold: titleHold, seasonHold: seasonHold, libGenSeen: -1, followUps: map[string]*followUp{}, followUpDelays: followUpDelays}
	svc.newServarr = func(in *store.ServarrInstance) *servarr.Client {
		return servarr.New(in.Kind, in.URL, in.APIKey, dryRun)
	}
	return svc
}

type SeasonProgress struct {
	Season   int  `json:"season"`
	Percent  int  `json:"percent" doc:"Episodes Sonarr has plus what is being downloaded, as a percentage of the season"`
	Episodes int  `json:"episodes,omitempty" doc:"Episodes of the season on disk"`
	Total    int  `json:"total,omitempty" doc:"Episodes the season is measured against: the aired ones, or the whole season while it is airing"`
	Airing   bool `json:"airing,omitempty" doc:"The season still has episodes to air; the request stays open until they are on disk"`
}

// LiveNotifier hears about the stage and progress of every request, for the ones followed from a phone.
// Calls must not block.
type LiveNotifier interface {
	Stage(id, stage string, percent, eta int)
	Progress(id string, percent, eta int)
	Removed(id string)
}

// SetLive plugs the follow service in.
func (s *Service) SetLive(l LiveNotifier) { s.live = l }

type Progress struct {
	Percent    int `json:"percent"`
	ETASeconds int `json:"etaSeconds"`
}

type UserRef struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

// View is the API shape of a request.
type View struct {
	ID               string           `json:"id"`
	Type             string           `json:"type" enum:"movie,tv"`
	TMDBID           int              `json:"tmdbId"`
	Title            string           `json:"title"`
	PosterPath       string           `json:"posterPath,omitempty"`
	ReleaseDate      string           `json:"releaseDate,omitempty"`
	Seasons          []int            `json:"seasons,omitempty"`
	Status           string           `json:"status" enum:"pending,approved,declined,failed,available"`
	Stage            string           `json:"stage" enum:"requested,approved,searching,downloading,available,declined,failed" doc:"User-facing lifecycle step"`
	RequestedBy      UserRef          `json:"requestedBy"`
	DecidedBy        *UserRef         `json:"decidedBy,omitempty"`
	DeclineReason    string           `json:"declineReason,omitempty"`
	DryRun           bool             `json:"dryRun" doc:"Approved in dry-run mode: nothing was sent to Radarr/Sonarr"`
	Error            string           `json:"error,omitempty"`
	QualityProfileID int              `json:"qualityProfileId,omitempty" doc:"Chosen quality profile (absent = the instance default)"`
	UHD              bool             `json:"uhd,omitempty" doc:"The quality profile allows 4K (2160p); absent when not (and from servers older than 4K requests)"`
	RootFolder       string           `json:"rootFolder,omitempty" doc:"Chosen root folder (absent = the instance default)"`
	Source           string           `json:"source,omitempty" doc:"Set when the request was imported from what Radarr/Sonarr already monitor"`
	SeasonNumbering  string           `json:"seasonNumbering,omitempty" enum:"tvdb,tmdb" doc:"Shows only: numbering of seasons, tvdb (Sonarr) or tmdb (made while Sonarr could not tell; translated when it is sent)"`
	Progress         *Progress        `json:"progress,omitempty"`
	SeasonProgress   []SeasonProgress `json:"seasonProgress,omitempty" doc:"Shows only: completion per season"`
	Events           []Event          `json:"events,omitempty" doc:"What happened to the request and when, oldest first. Requests older than this history show an approximate one"`
	CreatedAt        int64            `json:"createdAt"`
	UpdatedAt        int64            `json:"updatedAt"`
}

// Event is one step in the history of a request.
type Event struct {
	Kind string   `json:"kind" enum:"requested,approved,searching,downloading,available,declined,failed"`
	At   int64    `json:"at" doc:"Unix time of the step"`
	By   *UserRef `json:"by,omitempty" doc:"Who did it; absent when the server did"`
	Note string   `json:"note,omitempty" doc:"The decline reason, or the error of a failed step (admins only)"`
}

func (s *Service) stage(r *store.Request) (string, *Progress) {
	switch r.Status {
	case store.StatusPending:
		return "requested", nil
	case store.StatusDeclined, store.StatusFailed, store.StatusAvailable:
		return r.Status, nil
	}
	if r.SentAt == 0 {
		return "approved", nil // dry-run: never sent
	}
	s.mu.Lock()
	p, ok := s.progress[r.ID]
	s.mu.Unlock()
	if ok {
		return "downloading", &p
	}
	return "searching", nil
}

func (s *Service) views(ctx context.Context, rows []store.Request) ([]View, error) {
	ids := make([]string, 0, len(rows))
	people := map[string]bool{}
	for _, r := range rows {
		ids = append(ids, r.ID)
		people[r.RequestedBy] = true
		if r.DecidedBy != "" {
			people[r.DecidedBy] = true
		}
	}
	history, err := s.store.RequestEvents(ctx, ids)
	if err != nil {
		return nil, err
	}
	for _, evs := range history {
		for _, e := range evs {
			if e.ActorID != "" {
				people[e.ActorID] = true
			}
		}
	}
	pl := make([]string, 0, len(people))
	for id := range people {
		pl = append(pl, id)
	}
	names, err := s.store.UserNames(ctx, pl)
	if err != nil {
		return nil, err
	}
	seasons, err := s.store.RequestSeasons(ctx, ids)
	if err != nil {
		return nil, err
	}
	out := make([]View, 0, len(rows))
	for i := range rows {
		r := &rows[i]
		stage, prog := s.stage(r)
		v := View{
			ID: r.ID, Type: r.MediaType, TMDBID: int(r.TMDBID), Title: r.Title, PosterPath: r.PosterPath,
			ReleaseDate: r.ReleaseDate, Seasons: seasons[r.ID], Status: r.Status, Stage: stage,
			RequestedBy: UserRef{ID: r.RequestedBy, Name: names[r.RequestedBy]}, DeclineReason: r.DeclineReason,
			DryRun: r.DryRun == 1, Error: r.Error, Source: r.Source, SeasonNumbering: r.SeasonNumbering, QualityProfileID: r.ProfileID, UHD: r.UHD == 1, RootFolder: r.RootFolder, Progress: prog, SeasonProgress: s.seasonProgress(r.ID), CreatedAt: r.CreatedAt, UpdatedAt: r.UpdatedAt,
		}
		if r.Status == store.StatusAvailable && r.MediaType == "tv" {
			// nothing is downloading any more: every requested season is complete (the live percentages are gone)
			v.SeasonProgress = make([]SeasonProgress, 0, len(v.Seasons))
			for _, n := range v.Seasons {
				v.SeasonProgress = append(v.SeasonProgress, SeasonProgress{Season: n, Percent: 100})
			}
		}
		if r.DecidedBy != "" {
			v.DecidedBy = &UserRef{ID: r.DecidedBy, Name: names[r.DecidedBy]}
		}
		v.Events = []Event{}
		for _, e := range history[r.ID] {
			ev := Event{Kind: e.Kind, At: e.At, Note: e.Note}
			if e.ActorID != "" {
				ev.By = &UserRef{ID: e.ActorID, Name: names[e.ActorID]}
			}
			v.Events = append(v.Events, ev)
		}
		if len(v.Events) == 0 {
			v.Events = approximateEvents(r, stage, v.RequestedBy, v.DecidedBy)
		}
		out = append(out, v)
	}
	return out, nil
}

// approximateEvents is the history of a request made before steps were recorded: when it was asked, and the step it
// is at now (dated by its last change).
func approximateEvents(r *store.Request, stage string, requestedBy UserRef, decidedBy *UserRef) []Event {
	first := Event{Kind: "requested", At: r.CreatedAt}
	if r.RequestedBy != "" {
		first.By = &requestedBy
	}
	out := []Event{first}
	if stage == "requested" {
		return out
	}
	at := r.UpdatedAt
	if stage == "available" && r.AvailableAt > 0 {
		at = r.AvailableAt
	}
	cur := Event{Kind: stage, At: at}
	if stage == "approved" || stage == "declined" || stage == "failed" {
		cur.By = decidedBy
	}
	return append(out, cur)
}

// record writes a step of a request's history. It never fails the change it describes.
func (s *Service) record(ctx context.Context, id, kind, actor, note string) {
	if err := s.store.AddRequestEvent(ctx, id, kind, actor, truncate(note, 500)); err != nil {
		slog.Warn("request history", "id", id, "kind", kind, "err", err)
	}
}

func (s *Service) view(ctx context.Context, r *store.Request) (*View, error) {
	vs, err := s.views(ctx, []store.Request{*r})
	if err != nil {
		return nil, err
	}
	return &vs[0], nil
}

// ---- reads -----------------------------------------------------------------------------------

type ListParams struct {
	Filter     string // all | mine | pending | approved | available | declined | failed
	User       string // admins only: list this user's requests
	MediaType  string // with TMDBID: requests of one title
	TMDBID     int
	Take, Skip int
}

type ListResult struct {
	Total int
	Items []View
}

func canSee(u *store.User, r *store.Request) bool {
	return u.Can(perms.RequestView) || r.RequestedBy == u.ID
}

func (s *Service) List(ctx context.Context, u *store.User, p ListParams) (*ListResult, error) {
	f := store.RequestFilter{Take: p.Take, Skip: p.Skip, MediaType: p.MediaType, TMDBID: int64(p.TMDBID)}
	if !u.Can(perms.RequestView) || p.Filter == "mine" {
		f.RequestedBy = u.ID
	} else if p.User != "" {
		f.RequestedBy = p.User
	}
	switch p.Filter {
	case "pending", "approved", "available", "declined", "failed":
		f.Statuses = []string{p.Filter}
	case "unwatched":
		f.Unwatched = true // a person sees their own, an admin everyone's (or one person's)
	}
	rows, total, err := s.store.ListRequests(ctx, f)
	if err != nil {
		return nil, err
	}
	items, err := s.views(ctx, rows)
	for i := range items {
		redact(&items[i], u)
	}
	s.localizePosters(ctx, u, items)
	return &ListResult{Total: total, Items: items}, err
}

func (s *Service) Get(ctx context.Context, u *store.User, id string) (*View, error) {
	r, err := s.store.GetRequest(ctx, id)
	if err != nil {
		return nil, err
	}
	if !canSee(u, r) {
		return nil, store.ErrNotFound // do not reveal other users' requests
	}
	v, err := s.view(ctx, r)
	if v != nil {
		redact(v, u)
	}
	return v, err
}

// redact hides technical failure details (internal URLs, upstream response bodies) from
// everyone but admins; webhooks pass a nil user and never carry them either.
func redact(v *View, u *store.User) {
	if u != nil && u.Can(perms.ManageRequests) {
		return
	}
	if v.Error != "" {
		v.Error = "Sending to the download manager failed; an admin can see the details."
	}
	for i := range v.Events { // a failed step keeps its error for admins only, even after a retry cleared v.Error
		if v.Events[i].Kind == "failed" {
			v.Events[i].Note = ""
		}
	}
}

func (s *Service) Counts(ctx context.Context, u *store.User) (map[string]int, error) {
	uid := u.ID
	if u.Can(perms.RequestView) {
		uid = ""
	}
	c, err := s.store.RequestCounts(ctx, uid)
	if err != nil {
		return nil, err
	}
	for _, k := range []string{store.StatusPending, store.StatusApproved, store.StatusAvailable, store.StatusDeclined, store.StatusFailed} {
		if _, ok := c[k]; !ok {
			c[k] = 0
		}
	}
	return c, nil
}

// ---- create ------------------------------------------------------------------------------------

type CreateParams struct {
	Type    string
	TMDBID  int
	Seasons []int // TV only; empty = every regular season
	// Send with this quality profile / root folder instead of the instance defaults.
	Overrides *Overrides
	// SeasonNumbering is the numbering the person picked Seasons in (the detail's seasonNumbering); empty = not said.
	// A different one than the server's current numbering is ErrNumberingChanged.
	SeasonNumbering string
}

// Create records a request from a user. Requests from people who auto-approve (admins, managers, the
// auto-approve rights) are approved right away; the others wait for someone who may approve.
func (s *Service) Create(ctx context.Context, u *store.User, p CreateParams) (*View, error) {
	if p.Type != "movie" && p.Type != "tv" || p.TMDBID <= 0 {
		return nil, ErrInvalid
	}
	if !u.Mask().MayRequest(p.Type) {
		return nil, ErrForbidden
	}
	if p.Overrides != nil && p.Overrides.RootFolder != "" && !u.Can(perms.RequestAdvanced) {
		return nil, ErrForbidden // the quality profile is everyone's choice, the folder needs the advanced-requests right
	}
	d, err := s.media.Detail(ctx, media.Opts{Language: u.Language, Region: u.Region, Seasons: true}, p.Type, p.TMDBID)
	if err != nil {
		return nil, err // media.ErrNotFound / ErrNotConfigured pass through
	}
	if p.Type == "tv" && p.SeasonNumbering != "" && p.SeasonNumbering != d.SeasonNumbering {
		return nil, ErrNumberingChanged
	}
	if d.Availability == media.AvailabilityAvailable {
		return nil, ErrAlreadyAvailable
	}
	s.Annotate(ctx, d)
	if d.Monitored {
		return nil, ErrAlreadyMonitored
	}
	if p.Type == "movie" {
		active, err := s.store.ActiveRequestStatuses(ctx, p.Type, []int{p.TMDBID})
		if err != nil {
			return nil, err
		}
		if active[p.TMDBID] != "" {
			return nil, ErrDuplicate
		}
	}

	var seasons []int
	if p.Type == "tv" {
		valid, done, tracked := map[int]bool{}, map[int]bool{}, map[int]bool{}
		for _, sn := range d.Seasons {
			if sn.Number > 0 {
				valid[sn.Number] = true
				tracked[sn.Number] = sn.Monitored && !sn.Complete()
				done[sn.Number] = sn.Complete() || sn.Monitored
			}
		}
		if len(valid) == 0 {
			return nil, fmt.Errorf("%w: this show has no seasons yet", ErrInvalid)
		}
		// an active request covers only its own seasons: the others stay requestable (#94)
		requested, err := s.store.ActiveRequestedSeasons(ctx, p.TMDBID)
		if err != nil {
			return nil, err
		}
		if len(p.Seasons) == 0 {
			for n := range valid {
				if !done[n] && !requested[n] {
					seasons = append(seasons, n) // "every season" means every season the library still lacks
				}
			}
			if len(seasons) == 0 {
				for n := range requested {
					if valid[n] && !done[n] {
						return nil, ErrDuplicate
					}
				}
				for n := range tracked {
					if tracked[n] {
						return nil, ErrAlreadyMonitored
					}
				}
				return nil, ErrAlreadyAvailable
			}
		} else {
			seen := map[int]bool{}
			for _, n := range p.Seasons {
				if !valid[n] {
					return nil, fmt.Errorf("%w: season %d does not exist", ErrInvalid, n)
				}
				if tracked[n] {
					return nil, fmt.Errorf("%w: season %d", ErrAlreadyMonitored, n)
				}
				if done[n] {
					return nil, fmt.Errorf("%w: season %d is already in the library", ErrAlreadyAvailable, n)
				}
				if requested[n] {
					return nil, fmt.Errorf("%w: season %d", ErrDuplicate, n)
				}
				if !seen[n] {
					seen[n] = true
					seasons = append(seasons, n)
				}
			}
		}
		sort.Ints(seasons)
	}

	r := &store.Request{
		ID: store.NewID(), MediaType: p.Type, TMDBID: int64(p.TMDBID), Title: d.Title, PosterPath: d.PosterPath,
		ReleaseDate: d.ReleaseDate, RequestedBy: u.ID, Status: store.StatusPending,
	}
	if p.Type == "tv" {
		r.SeasonNumbering = d.SeasonNumbering // 'tmdb' while Sonarr cannot tell: checked again when it is sent
	}
	if p.Overrides != nil {
		if p.Overrides.ProfileID != nil {
			r.ProfileID = *p.Overrides.ProfileID
		}
		r.RootFolder = p.Overrides.RootFolder
	}
	mask := u.Mask()
	uhd, err := s.profileUHD(ctx, p.Type, r.ProfileID)
	switch {
	case errors.Is(err, ErrNoInstance): // nothing to check against: decided when it is approved
	case err != nil:
		// Only refuse when the answer matters: the 4K right, or an auto-approval that 4K would not get.
		if !mask.MayRequest4K(p.Type) || mask.AutoApproves(p.Type, false) != mask.AutoApproves(p.Type, true) {
			return nil, err
		}
	case uhd && !mask.MayRequest4K(p.Type):
		return nil, ErrNo4K
	}
	r.UHD = b2i(uhd)
	needed := 1
	if p.Type == "tv" {
		needed = len(seasons)
	}
	if err := s.checkQuota(ctx, u, p.Type, needed); err != nil {
		return nil, err
	}
	if err := s.store.CreateRequest(ctx, r, seasons); err != nil {
		return nil, err
	}
	s.record(ctx, r.ID, "requested", u.ID, "")
	s.changed(ctx, r)
	ev := s.event(ctx, notify.RequestCreated, r, u.ID)
	ev.Users, ev.Admins, ev.Needs = nil, true, int64(perms.ManageRequests)
	s.notify.Send(ev)

	if mask.AutoApproves(p.Type, uhd) {
		v, err := s.approve(ctx, u, r.ID, p.Overrides, true)
		if err != nil { // may still wait for a decision
			s.pushCreatedIfPending(ctx, r)
		}
		if errors.Is(err, ErrNoInstance) {
			return s.view(ctx, r) // stays pending until a Radarr/Sonarr instance is configured
		}
		return v, err
	}
	s.pushCreated(r)
	return s.view(ctx, r)
}

// ---- decisions ----------------------------------------------------------------------------------

type Overrides struct {
	ProfileID  *int
	RootFolder string
}

// Approve (or retry a failed request) and send it to Radarr/Sonarr unless dry-run is on.
func (s *Service) Approve(ctx context.Context, by *store.User, id string, ov *Overrides) (*View, error) {
	if !by.Can(perms.ManageRequests) {
		return nil, ErrForbidden
	}
	return s.approve(ctx, by, id, ov, false)
}

// approve does the work of Approve without checking the right: Create uses it for people who auto-approve.
// auto is true when the requester's own rights approve the request as it is made.
func (s *Service) approve(ctx context.Context, by *store.User, id string, ov *Overrides, auto bool) (*View, error) {
	r, err := s.store.GetRequest(ctx, id)
	if err != nil {
		return nil, err
	}
	if r.Status != store.StatusPending && r.Status != store.StatusFailed {
		return nil, ErrBadState
	}
	kind := servarr.KindRadarr
	if r.MediaType == "tv" {
		kind = servarr.KindSonarr
	}
	inst, err := s.store.DefaultServarr(ctx, kind)
	if errors.Is(err, store.ErrNotFound) {
		return nil, ErrNoInstance
	}
	if err != nil {
		return nil, err
	}
	profile, root := inst.QualityProfileID, inst.RootFolder
	if ov != nil && ov.ProfileID == nil && ov.RootFolder == "" {
		ov = nil // nothing chosen now
	}
	if ov == nil && (r.ProfileID > 0 || r.RootFolder != "") { // what the requester chose
		ov = &Overrides{RootFolder: r.RootFolder}
		if r.ProfileID > 0 {
			pid := r.ProfileID
			ov.ProfileID = &pid
		}
	}
	explicitRoot := ov != nil && ov.RootFolder != ""
	if ov != nil {
		if ov.ProfileID != nil {
			profile = *ov.ProfileID
		}
		if ov.RootFolder != "" {
			root = ov.RootFolder
		}
	}
	if !explicitRoot && r.MediaType == "movie" && inst.GenreRoots != "" {
		if d, err := s.media.Detail(ctx, media.Opts{}, "movie", int(r.TMDBID)); err == nil {
			if gr := GenreRoot(inst.GenreRoots, d.Genres); gr != "" {
				root = gr
			}
		}
	}

	seriesType := ""
	if !explicitRoot && r.MediaType == "tv" && inst.AnimeRoot != "" {
		if d, err := s.media.Detail(ctx, media.Opts{}, "tv", int(r.TMDBID)); err == nil && IsAnime(d) {
			root, seriesType = inst.AnimeRoot, "anime"
		}
	}

	if ov != nil { // remember what was sent, for retries and the edit dialog
		if ov.ProfileID != nil {
			r.ProfileID = *ov.ProfileID
		}
		if ov.RootFolder != "" {
			r.RootFolder = ov.RootFolder
		}
	}
	client := s.newServarr(inst)
	// Decide 4K on the profile actually sent. Best effort: when Radarr/Sonarr cannot list its profiles, the send fails too.
	if profiles, err := client.QualityProfiles(ctx); err == nil {
		uhd := servarr.IsUHD(profiles, profile)
		if uhd && !by.Mask().MayRequest4K(r.MediaType) {
			return nil, ErrNo4K
		}
		r.UHD = b2i(uhd)
	}
	was := r.Status
	r.DecidedBy, r.InstanceID, r.DeclineReason, r.Error = by.ID, inst.ID, "", ""
	servarrID, sendErr := s.send(ctx, client, r, profile, root, seriesType)
	switch {
	case errors.Is(sendErr, servarr.ErrDryRun):
		r.Status, r.DryRun, r.SentAt, r.ServarrID = store.StatusApproved, 1, 0, 0
		slog.Info("dry-run: request approved but not sent", "title", r.Title, "type", r.MediaType)
	case sendErr != nil:
		r.Status, r.Error = store.StatusFailed, truncate(sendErr.Error(), 500)
	default:
		r.Status, r.DryRun, r.SentAt, r.ServarrID = store.StatusApproved, 0, time.Now().Unix(), int64(servarrID)
	}
	// Only over the state checked above: the library may have closed the request (CloseFulfilled) or
	// someone decided it while Radarr/Sonarr answered.
	ok, err := s.store.UpdateRequestIf(ctx, r, store.StatusPending, store.StatusFailed)
	if err != nil {
		return nil, err
	}
	if !ok {
		if r.SentAt > 0 {
			slog.Warn("request changed while it was sent to Radarr/Sonarr; it keeps its new state", "id", r.ID, "title", r.Title)
		}
		return nil, ErrBadState
	}
	if r.Status == store.StatusFailed {
		s.record(ctx, r.ID, "failed", by.ID, r.Error)
	} else {
		s.record(ctx, r.ID, "approved", by.ID, "")
		if r.SentAt > 0 {
			s.record(ctx, r.ID, "searching", "", "")
		}
	}
	s.changed(ctx, r)
	if !auto { // approved as it was made: no alert went out
		s.withdrawCreated(r, was)
	}
	if r.Status == store.StatusFailed {
		s.notify.Send(s.event(ctx, notify.RequestFailed, r, by.ID))
		s.notify.Push(notify.PushEvent{Name: "request.failed", ID: r.ID, Subject: r.Title, Users: []string{r.RequestedBy}, Skip: by.ID})
	} else {
		if auto { // the requester approved it themselves: tell them and the admins
			ev := s.event(ctx, notify.RequestAutoApproved, r, "")
			ev.Admins, ev.Needs = true, int64(perms.ManageRequests)
			s.notify.Send(ev)
		} else {
			s.notify.Send(s.event(ctx, notify.RequestApproved, r, by.ID))
		}
		s.notify.Push(notify.PushEvent{Name: "request.approved", ID: r.ID, Subject: r.Title, Users: []string{r.RequestedBy}, Skip: by.ID})
	}
	return s.view(ctx, r)
}

// IsAnime reports whether a show looks like anime: TMDB has no anime genre, so the rule is
// "Animation" (genre 16) with Japanese as the original language.
func IsAnime(d *media.Detail) bool {
	if d.OriginalLanguage != "ja" {
		return false
	}
	for _, g := range d.Genres {
		if g.ID == 16 {
			return true
		}
	}
	return false
}

// GenreRoot picks the root folder for a movie from the instance's genre map (JSON
// {"<tmdb genre id>": "<folder>"}): the first of the movie's genres that has a mapping wins.
func GenreRoot(genreRootsJSON string, genres []media.Genre) string {
	var m map[string]string
	if json.Unmarshal([]byte(genreRootsJSON), &m) != nil {
		return ""
	}
	for _, g := range genres {
		if p := m[strconv.Itoa(g.ID)]; p != "" {
			return p
		}
	}
	return ""
}

func (s *Service) send(ctx context.Context, c *servarr.Client, r *store.Request, profile int, root, seriesType string) (int, error) {
	if r.MediaType == "movie" {
		return c.AddMovie(ctx, int(r.TMDBID), profile, root)
	}
	d, err := s.media.Detail(ctx, media.Opts{Seasons: true}, "tv", int(r.TMDBID))
	if err != nil {
		return 0, err
	}
	if d.TVDBID == 0 {
		return 0, errors.New("TMDB has no TVDB id for this show, so Sonarr cannot add it")
	}
	stored, err := s.store.RequestSeasons(ctx, []string{r.ID})
	if err != nil {
		return 0, err
	}
	seasons, err := s.sonarrSeasonsFor(ctx, r, stored[r.ID])
	if err != nil {
		return 0, err
	}
	if r.SeasonNumbering == media.NumberingTMDB && d.SeasonNumbering == media.NumberingTVDB {
		if !slices.Equal(seasons, stored[r.ID]) {
			if err := s.store.ReplaceRequestSeasons(ctx, r.ID, seasons); err != nil {
				return 0, err
			}
		}
		r.SeasonNumbering = media.NumberingTVDB // saved with the rest of the request by approve
	}
	return c.AddSeries(ctx, d.TVDBID, profile, root, seasons, seriesType)
}

func (s *Service) Decline(ctx context.Context, by *store.User, id, reason string) (*View, error) {
	if !by.Can(perms.ManageRequests) {
		return nil, ErrForbidden
	}
	r, err := s.store.GetRequest(ctx, id)
	if err != nil {
		return nil, err
	}
	if r.Status != store.StatusPending && r.Status != store.StatusFailed {
		return nil, ErrBadState
	}
	was := r.Status
	r.Status, r.DecidedBy, r.DeclineReason = store.StatusDeclined, by.ID, truncate(reason, 500)
	ok, err := s.store.UpdateRequestIf(ctx, r, store.StatusPending, store.StatusFailed)
	if err != nil {
		return nil, err
	}
	if !ok {
		return nil, ErrBadState // closed by the library or decided meanwhile
	}
	s.record(ctx, r.ID, "declined", by.ID, r.DeclineReason)
	s.changed(ctx, r)
	s.withdrawCreated(r, was)
	s.notify.Send(s.event(ctx, notify.RequestDeclined, r, by.ID))
	s.notify.Push(notify.PushEvent{Name: "request.declined", ID: r.ID, Subject: r.Title, Users: []string{r.RequestedBy}, Skip: by.ID})
	return s.view(ctx, r)
}

// Delete removes a request. Admins can delete any; owners only their unfinished ones.
func (s *Service) Delete(ctx context.Context, u *store.User, id string) error {
	r, err := s.store.GetRequest(ctx, id)
	if err != nil {
		return err
	}
	if !canSee(u, r) {
		return store.ErrNotFound
	}
	if !u.Can(perms.ManageRequests) && r.RequestedBy != u.ID { // seeing everyone's requests is not deleting them
		return ErrForbidden
	}
	if !u.Can(perms.ManageRequests) && r.Status != store.StatusPending && r.Status != store.StatusDeclined && r.Status != store.StatusFailed {
		return ErrForbidden
	}
	if err := s.removeFromServarr(ctx, r); err != nil {
		return err
	}
	if err := s.store.DeleteRequest(ctx, id); err != nil {
		return err
	}
	s.clearProgress(id)
	s.hub.Publish("request.updated", r.RequestedBy, map[string]any{"id": id, "status": "deleted", "stage": "deleted"}, false)
	if s.live != nil {
		s.live.Removed(id)
	}
	s.withdrawCreated(r, r.Status)
	return nil
}

func (s *Service) Progress(ctx context.Context, u *store.User, id string) (*View, error) {
	return s.Get(ctx, u, id)
}

// ---- events / notifications ----------------------------------------------------------------

func (s *Service) changed(ctx context.Context, r *store.Request) {
	stage, percent, eta := s.LiveState(r)
	s.hub.Publish("request.updated", r.RequestedBy, map[string]any{"id": r.ID, "status": r.Status, "stage": stage}, false)
	if s.live != nil {
		s.live.Stage(r.ID, stage, percent, eta)
	}
}

// LiveState is the stage and progress of a request as the follow service pushes them.
func (s *Service) LiveState(r *store.Request) (stage string, percent, eta int) {
	stage, p := s.stage(r)
	if p != nil {
		percent, eta = p.Percent, p.ETASeconds
	}
	if stage == "available" {
		percent = 100
	}
	return stage, percent, eta
}

type payload struct {
	Request View `json:"request"`
}

// event builds the webhook event of a request; skip is who caused it.
func (s *Service) event(ctx context.Context, name string, r *store.Request, skip string) notify.Event {
	ev := notify.Event{Name: name, RequestedBy: r.RequestedBy, Users: []string{r.RequestedBy}, Skip: skip,
		Media: &notify.Media{TMDBID: int(r.TMDBID), Type: r.MediaType, Title: r.Title, Status: r.Status, Is4K: r.UHD == 1, PosterPath: r.PosterPath}}
	if len(r.ReleaseDate) >= 4 {
		ev.Media.Year = r.ReleaseDate[:4]
	}
	if r.Status == store.StatusDeclined {
		ev.Reason = r.DeclineReason
	}
	ev.Data = s.payload(ctx, r)
	if p, ok := ev.Data.(payload); ok {
		ev.Request = p.Request
	}
	return ev
}

func (s *Service) payload(ctx context.Context, r *store.Request) any {
	v, err := s.view(ctx, r)
	if err != nil {
		return map[string]any{"id": r.ID}
	}
	redact(v, nil)
	return payload{Request: *v}
}

func truncate(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n]
}

// ---- options ------------------------------------------------------------------------------------

type Options struct {
	InstanceName string                   `json:"instanceName"`
	ProfileID    int                      `json:"qualityProfileId" doc:"The instance default"`
	RootFolder   string                   `json:"rootFolder" doc:"The instance default"`
	Profiles     []servarr.QualityProfile `json:"profiles"`
	RootFolders  []servarr.RootFolder     `json:"rootFolders"`
}

// Options lists what an admin may pick when requesting: the default instance's quality profiles
// and root folders (read-only calls). ErrNoInstance when none is configured.
func (s *Service) Options(ctx context.Context, mediaType string) (*Options, error) {
	kind := servarr.KindRadarr
	if mediaType == "tv" {
		kind = servarr.KindSonarr
	}
	inst, err := s.store.DefaultServarr(ctx, kind)
	if errors.Is(err, store.ErrNotFound) {
		return nil, ErrNoInstance
	}
	if err != nil {
		return nil, err
	}
	c := s.newServarr(inst)
	out := &Options{InstanceName: inst.Name, ProfileID: inst.QualityProfileID, RootFolder: inst.RootFolder}
	if out.Profiles, err = c.QualityProfiles(ctx); err != nil {
		return nil, fmt.Errorf("%s: %w", inst.Name, err)
	}
	if out.RootFolders, err = c.RootFolders(ctx); err != nil {
		return nil, fmt.Errorf("%s: %w", inst.Name, err)
	}
	return out, nil
}

func nowUnix() int64 { return time.Now().Unix() }

// profileUHD reports whether a quality profile of the default instance for mediaType allows 4K (profile 0 = the
// instance default). ErrNoInstance when none is configured, ErrServarrDown when its profiles cannot be read.
func (s *Service) profileUHD(ctx context.Context, mediaType string, profile int) (bool, error) {
	kind := servarr.KindRadarr
	if mediaType == "tv" {
		kind = servarr.KindSonarr
	}
	inst, err := s.store.DefaultServarr(ctx, kind)
	if errors.Is(err, store.ErrNotFound) {
		return false, ErrNoInstance
	}
	if err != nil {
		return false, err
	}
	if profile <= 0 {
		profile = inst.QualityProfileID
	}
	profiles, err := s.newServarr(inst).QualityProfiles(ctx)
	if err != nil {
		return false, fmt.Errorf("%w: %s: %v", ErrServarrDown, inst.Name, err)
	}
	return servarr.IsUHD(profiles, profile), nil
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

// removeFromServarr takes a request that was sent to Radarr/Sonarr (and is not downloaded yet) out
// of there too. Files on disk are never deleted, finished requests are left alone, and dry-run
// blocks it like every other write. A title that is already gone from Radarr/Sonarr is fine.
func (s *Service) removeFromServarr(ctx context.Context, r *store.Request) error {
	if r.SentAt == 0 || r.ServarrID == 0 || (r.Status != store.StatusApproved && r.Status != store.StatusFailed) {
		return nil
	}
	inst, err := s.store.GetServarr(ctx, r.InstanceID)
	if err != nil {
		return nil // the instance itself was removed
	}
	err = s.newServarr(inst).DeleteMedia(ctx, int(r.ServarrID))
	switch {
	case err == nil, errors.Is(err, servarr.ErrDryRun), servarr.IsNotFound(err):
		return nil
	}
	return fmt.Errorf("%w: %v", ErrServarrFailed, err)
}

// UpdateOptions changes the quality profile / root folder of a request that has not been sent yet
// (or failed). The requester and admins may do it.
func (s *Service) UpdateOptions(ctx context.Context, u *store.User, id string, ov Overrides) (*View, error) {
	r, err := s.store.GetRequest(ctx, id)
	if err != nil {
		return nil, err
	}
	if !canSee(u, r) {
		return nil, store.ErrNotFound
	}
	if r.Status != store.StatusPending && r.Status != store.StatusFailed {
		return nil, ErrBadState
	}
	folderAllowed := u.Can(perms.RequestAdvanced)
	if ov.RootFolder != "" && !folderAllowed {
		return nil, ErrForbidden
	}
	r.ProfileID = 0
	if folderAllowed {
		r.RootFolder = ov.RootFolder
	}
	if ov.ProfileID != nil {
		r.ProfileID = *ov.ProfileID
	}
	uhd, err := s.profileUHD(ctx, r.MediaType, r.ProfileID)
	switch {
	case errors.Is(err, ErrNoInstance):
	case err != nil:
		if !u.Mask().MayRequest4K(r.MediaType) {
			return nil, err
		}
	case uhd && !u.Mask().MayRequest4K(r.MediaType):
		return nil, ErrNo4K
	}
	r.UHD = b2i(uhd)
	if err := s.store.UpdateRequest(ctx, r); err != nil {
		return nil, err
	}
	s.changed(ctx, r)
	v, err := s.view(ctx, r)
	if v != nil {
		redact(v, u)
	}
	return v, err
}

func (s *Service) seasonProgress(id string) []SeasonProgress {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.seasons[id]
}

// localizePosters swaps the poster stored with each request (the language it was made in, or an import's)
// for TMDB's poster in the viewer's language, so a title looks the same everywhere.
func (s *Service) localizePosters(ctx context.Context, u *store.User, items []View) {
	if s.media == nil || len(items) == 0 {
		return
	}
	refs := make([]media.PosterRef, len(items))
	for i, it := range items {
		refs[i] = media.PosterRef{Type: it.Type, TMDBID: it.TMDBID}
	}
	for i, path := range s.media.Posters(ctx, media.Opts{Language: u.Language, Region: u.Region}, refs) {
		if path != "" {
			items[i].PosterPath = path
		}
	}
}
