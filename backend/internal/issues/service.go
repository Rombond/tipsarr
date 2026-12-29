// Package issues lets users report a problem with a title (bad video, missing subtitles...)
// and lets admins follow it up in a comment thread.
package issues

import (
	"context"
	"errors"
	"strings"
	"unicode/utf8"

	"github.com/Rombond/tipsarr/backend/internal/events"
	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/notify"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/Rombond/tipsarr/backend/internal/requests"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

var (
	ErrInvalid   = errors.New("invalid issue")
	ErrForbidden = errors.New("not allowed")
	// ErrNotInLibrary: a problem can only be reported on a title Jellyfin has (fully or partly).
	ErrNotInLibrary = errors.New("media is not in the library")
)

var Kinds = []string{"video", "audio", "subtitles", "other"}

// Arr is what the issues need from Radarr/Sonarr (the requests service).
type Arr interface {
	ArrLink(ctx context.Context, o media.Opts, typ string, tmdbID int) (*requests.ArrLink, error)
	ArrSearch(ctx context.Context, o media.Opts, typ string, tmdbID, season, episode int) error
}

type Service struct {
	store  *store.Store
	media  *media.Service
	hub    *events.Hub
	notify *notify.Service
	arr    Arr
}

// SetArr wires Radarr/Sonarr in; without it the Radarr/Sonarr actions answer requests.ErrNoInstance.
func (s *Service) SetArr(a Arr) { s.arr = a }

func New(s *store.Store, m *media.Service, h *events.Hub, n *notify.Service) *Service {
	return &Service{store: s, media: m, hub: h, notify: n}
}

type IssueUser struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type IssueView struct {
	ID           string     `json:"id"`
	Type         string     `json:"type" enum:"movie,tv"`
	TMDBID       int        `json:"tmdbId"`
	Title        string     `json:"title"`
	PosterPath   string     `json:"posterPath,omitempty"`
	Kind         string     `json:"kind" enum:"video,audio,subtitles,other"`
	Season       int        `json:"season,omitempty"`
	Episode      int        `json:"episode,omitempty"`
	Status       string     `json:"status" enum:"open,resolved"`
	CreatedBy    IssueUser  `json:"createdBy"`
	ResolvedBy   *IssueUser `json:"resolvedBy,omitempty"`
	CommentCount int        `json:"commentCount"`
	CreatedAt    int64      `json:"createdAt"`
	UpdatedAt    int64      `json:"updatedAt"`
}

type IssueComment struct {
	ID        string    `json:"id"`
	User      IssueUser `json:"user"`
	Message   string    `json:"message"`
	CreatedAt int64     `json:"createdAt"`
}

type IssueThread struct {
	IssueView
	Comments []IssueComment `json:"comments"`
}

func canSee(u *store.User, i *store.Issue) bool {
	return u.Can(perms.ViewIssues) || i.CreatedBy == u.ID
}

// canAct is who may comment on, resolve or reopen an issue: the reporter and people who manage issues.
func canAct(u *store.User, i *store.Issue) bool {
	return u.Can(perms.ManageIssues) || i.CreatedBy == u.ID
}

type CreateParams struct {
	Type    string
	TMDBID  int
	Kind    string
	Season  int
	Episode int
	Message string
}

func (s *Service) Create(ctx context.Context, u *store.User, p CreateParams) (*IssueThread, error) {
	if !u.Can(perms.CreateIssues) {
		return nil, ErrForbidden
	}
	msg := strings.TrimSpace(p.Message)
	valid := false
	for _, k := range Kinds {
		valid = valid || k == p.Kind
	}
	if !valid || (p.Type != "movie" && p.Type != "tv") || p.TMDBID <= 0 || msg == "" || utf8.RuneCountInString(msg) > 2000 {
		return nil, ErrInvalid
	}
	if p.Type == "movie" {
		p.Season, p.Episode = 0, 0
	}
	d, err := s.media.Detail(ctx, media.Opts{Language: u.Language, Region: u.Region, Seasons: true}, p.Type, p.TMDBID)
	if err != nil {
		return nil, err
	}
	if d.Availability == media.AvailabilityNone || d.Availability == "" {
		return nil, ErrNotInLibrary
	}
	i := &store.Issue{
		ID: store.NewID(), MediaType: p.Type, TMDBID: int64(p.TMDBID), Title: d.Title, PosterPath: d.PosterPath,
		Kind: p.Kind, SeasonNumber: p.Season, EpisodeNumber: p.Episode, Status: store.IssueOpen, CreatedBy: u.ID,
	}
	if err := s.store.CreateIssue(ctx, i, msg); err != nil {
		return nil, err
	}
	v, err := s.detail(ctx, i)
	if err != nil {
		return nil, err
	}
	s.changed(i)
	ev := issueEvent(notify.IssueCreated, v, map[string]any{"issue": v.IssueView, "message": msg}, u.ID)
	ev.Users, ev.Comment = nil, &notify.Comment{Message: msg, UserID: u.ID, Name: u.Name}
	ev.Admins, ev.Needs = true, int64(perms.ManageIssues)
	s.notify.Send(ev)
	s.notify.Push(notify.PushEvent{Name: "issue.created", ID: i.ID, Subject: i.Title, Admins: true, Needs: int64(perms.ManageIssues), Skip: u.ID})
	return v, nil
}

func (s *Service) views(ctx context.Context, rows []store.Issue) ([]IssueView, map[string][]store.IssueComment, error) {
	ids := make([]string, len(rows))
	people := map[string]bool{}
	for i, r := range rows {
		ids[i] = r.ID
		people[r.CreatedBy] = true
		if r.ResolvedBy != "" {
			people[r.ResolvedBy] = true
		}
	}
	comments, err := s.store.IssueComments(ctx, ids)
	if err != nil {
		return nil, nil, err
	}
	byIssue := map[string][]store.IssueComment{}
	for _, c := range comments {
		byIssue[c.IssueID] = append(byIssue[c.IssueID], c)
		people[c.UserID] = true
	}
	pl := make([]string, 0, len(people))
	for id := range people {
		pl = append(pl, id)
	}
	names, err := s.store.UserNames(ctx, pl)
	if err != nil {
		return nil, nil, err
	}
	out := make([]IssueView, len(rows))
	for i, r := range rows {
		v := IssueView{
			ID: r.ID, Type: r.MediaType, TMDBID: int(r.TMDBID), Title: r.Title, PosterPath: r.PosterPath, Kind: r.Kind,
			Season: r.SeasonNumber, Episode: r.EpisodeNumber, Status: r.Status,
			CreatedBy: IssueUser{ID: r.CreatedBy, Name: names[r.CreatedBy]}, CommentCount: len(byIssue[r.ID]),
			CreatedAt: r.CreatedAt, UpdatedAt: r.UpdatedAt,
		}
		if r.ResolvedBy != "" {
			v.ResolvedBy = &IssueUser{ID: r.ResolvedBy, Name: names[r.ResolvedBy]}
		}
		out[i] = v
	}
	return out, byIssue, nil
}

func (s *Service) detail(ctx context.Context, i *store.Issue) (*IssueThread, error) {
	vs, comments, err := s.views(ctx, []store.Issue{*i})
	if err != nil {
		return nil, err
	}
	names, err := s.store.UserNames(ctx, commentUsers(comments[i.ID]))
	if err != nil {
		return nil, err
	}
	d := &IssueThread{IssueView: vs[0], Comments: []IssueComment{}}
	for _, c := range comments[i.ID] {
		d.Comments = append(d.Comments, IssueComment{ID: c.ID, User: IssueUser{ID: c.UserID, Name: names[c.UserID]}, Message: c.Message, CreatedAt: c.CreatedAt})
	}
	return d, nil
}

func commentUsers(cs []store.IssueComment) []string {
	seen := map[string]bool{}
	var out []string
	for _, c := range cs {
		if !seen[c.UserID] {
			seen[c.UserID] = true
			out = append(out, c.UserID)
		}
	}
	return out
}

type ListParams struct {
	Filter     string // all | open | resolved
	MediaType  string // with TMDBID: issues of one title
	TMDBID     int
	Take, Skip int
}

type ListResult struct {
	Total int
	Items []IssueView
}

func (s *Service) List(ctx context.Context, u *store.User, p ListParams) (*ListResult, error) {
	f := store.IssueFilter{Take: p.Take, Skip: p.Skip, MediaType: p.MediaType, TMDBID: p.TMDBID}
	if !u.Can(perms.ViewIssues) {
		f.CreatedBy = u.ID
	}
	if p.Filter == "open" || p.Filter == "resolved" {
		f.Status = p.Filter
	}
	rows, total, err := s.store.ListIssues(ctx, f)
	if err != nil {
		return nil, err
	}
	items, _, err := s.views(ctx, rows)
	return &ListResult{Total: total, Items: items}, err
}

func (s *Service) Counts(ctx context.Context, u *store.User) (open, resolved int, err error) {
	by := u.ID
	if u.Can(perms.ViewIssues) {
		by = ""
	}
	return s.store.IssueCounts(ctx, by)
}

// KindCounts counts the issues u may see by kind.
func (s *Service) KindCounts(ctx context.Context, u *store.User) (map[string]int, error) {
	by := u.ID
	if u.Can(perms.ViewIssues) {
		by = ""
	}
	return s.store.IssueKindCounts(ctx, by)
}

func (s *Service) Get(ctx context.Context, u *store.User, id string) (*IssueThread, error) {
	i, err := s.store.GetIssue(ctx, id)
	if err != nil {
		return nil, err
	}
	if !canSee(u, i) {
		return nil, store.ErrNotFound
	}
	return s.detail(ctx, i)
}

func (s *Service) Comment(ctx context.Context, u *store.User, id, message string) (*IssueThread, error) {
	msg := strings.TrimSpace(message)
	if msg == "" || utf8.RuneCountInString(msg) > 2000 {
		return nil, ErrInvalid
	}
	i, err := s.store.GetIssue(ctx, id)
	if err != nil {
		return nil, err
	}
	if !canSee(u, i) {
		return nil, store.ErrNotFound
	}
	if !canAct(u, i) {
		return nil, ErrForbidden
	}
	if err := s.store.AddIssueComment(ctx, &store.IssueComment{ID: store.NewID(), IssueID: id, UserID: u.ID, Message: msg}); err != nil {
		return nil, err
	}
	d, err := s.detail(ctx, i)
	if err != nil {
		return nil, err
	}
	s.changed(i)
	ev := issueEvent(notify.IssueCommented, d, map[string]any{"issue": d.IssueView, "comment": msg, "by": IssueUser{ID: u.ID, Name: u.Name}}, u.ID)
	ev.Comment = &notify.Comment{Message: msg, UserID: u.ID, Name: u.Name}
	ev.Admins, ev.Needs = true, int64(perms.ManageIssues)
	s.notify.Send(ev)
	s.notify.Push(notify.PushEvent{Name: "issue.comment", ID: i.ID, Subject: i.Title, Users: []string{i.CreatedBy}, Admins: true, Needs: int64(perms.ManageIssues), Skip: u.ID})
	return d, nil
}

// SetResolved resolves or reopens an issue. People who manage issues and the reporter may do either.
func (s *Service) SetResolved(ctx context.Context, u *store.User, id string, resolved bool) (*IssueThread, error) {
	i, err := s.store.GetIssue(ctx, id)
	if err != nil {
		return nil, err
	}
	if !canSee(u, i) {
		return nil, store.ErrNotFound
	}
	if !canAct(u, i) {
		return nil, ErrForbidden
	}
	wasOpen := i.Status == store.IssueOpen
	if resolved {
		i.Status, i.ResolvedBy = store.IssueResolved, u.ID
	} else {
		i.Status, i.ResolvedBy = store.IssueOpen, ""
	}
	if err := s.store.UpdateIssue(ctx, i); err != nil {
		return nil, err
	}
	d, err := s.detail(ctx, i)
	if err != nil {
		return nil, err
	}
	s.changed(i)
	if resolved {
		s.notify.Send(issueEvent(notify.IssueResolved, d, map[string]any{"issue": d.IssueView}, u.ID))
		s.notify.Push(notify.PushEvent{Name: "issue.resolved", ID: i.ID, Subject: i.Title, Users: []string{i.CreatedBy}, Skip: u.ID})
	} else if !wasOpen {
		s.notify.Send(issueEvent(notify.IssueReopened, d, map[string]any{"issue": d.IssueView}, u.ID))
	}
	return d, nil
}

func (s *Service) Delete(ctx context.Context, u *store.User, id string) error {
	if !u.Can(perms.ManageIssues) {
		return ErrForbidden
	}
	i, err := s.store.GetIssue(ctx, id)
	if err != nil {
		return err
	}
	if err := s.store.DeleteIssue(ctx, id); err != nil {
		return err
	}
	s.hub.Publish("issue.updated", i.CreatedBy, map[string]any{"id": id, "status": "deleted"}, false)
	return nil
}

func (s *Service) changed(i *store.Issue) {
	s.hub.Publish("issue.updated", i.CreatedBy, map[string]any{"id": i.ID, "status": i.Status}, false)
}

// arrIssue loads the issue for a Radarr/Sonarr action, which only people who manage issues may start.
func (s *Service) arrIssue(ctx context.Context, u *store.User, id string) (*store.Issue, error) {
	if !u.Can(perms.ManageIssues) {
		return nil, ErrForbidden
	}
	i, err := s.store.GetIssue(ctx, id)
	if err != nil {
		return nil, err
	}
	if s.arr == nil {
		return nil, requests.ErrNoInstance
	}
	return i, nil
}

// ArrLink is the address of the issue's title in Radarr/Sonarr.
func (s *Service) ArrLink(ctx context.Context, u *store.User, id string) (*requests.ArrLink, error) {
	i, err := s.arrIssue(ctx, u, id)
	if err != nil {
		return nil, err
	}
	return s.arr.ArrLink(ctx, media.Opts{Language: u.Language, Region: u.Region}, i.MediaType, int(i.TMDBID))
}

// Search starts an automatic Radarr/Sonarr search for the issue's title (its season or episode when it names one).
func (s *Service) Search(ctx context.Context, u *store.User, id string) error {
	i, err := s.arrIssue(ctx, u, id)
	if err != nil {
		return err
	}
	return s.arr.ArrSearch(ctx, media.Opts{Language: u.Language, Region: u.Region}, i.MediaType, int(i.TMDBID), i.SeasonNumber, i.EpisodeNumber)
}

// issueEvent builds the webhook event of an issue: it concerns the reporter and everyone who commented.
func issueEvent(name string, d *IssueThread, data map[string]any, skip string) notify.Event {
	users := []string{d.CreatedBy.ID}
	for _, c := range d.Comments {
		users = append(users, c.User.ID)
	}
	return notify.Event{Name: name, Data: data, Issue: d, IssueID: d.ID, Users: users, Skip: skip,
		Media: &notify.Media{TMDBID: d.TMDBID, Type: d.Type, Title: d.Title, Status: d.Status, PosterPath: d.PosterPath}}
}
