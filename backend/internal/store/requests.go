package store

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"slices"
	"time"

	"github.com/uptrace/bun"
)

// NewID returns a random 128-bit hex id.
func NewID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// ---- servarr instances ----------------------------------------------------------------

func (s *Store) ListServarr(ctx context.Context) ([]ServarrInstance, error) {
	var rows []ServarrInstance
	if err := s.DB.NewSelect().Model(&rows).Order("kind", "created_at").Scan(ctx); err != nil {
		return nil, err
	}
	for i := range rows {
		if err := s.openServarr(&rows[i]); err != nil {
			return nil, err
		}
	}
	return rows, nil
}

func (s *Store) GetServarr(ctx context.Context, id string) (*ServarrInstance, error) {
	in := new(ServarrInstance)
	err := s.DB.NewSelect().Model(in).Where("id = ?", id).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	return in, s.openServarr(in)
}

// DefaultServarr returns the default instance of a kind, or ErrNotFound.
func (s *Store) DefaultServarr(ctx context.Context, kind string) (*ServarrInstance, error) {
	in := new(ServarrInstance)
	err := s.DB.NewSelect().Model(in).Where("kind = ?", kind).Order("is_default DESC", "created_at").Limit(1).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	return in, s.openServarr(in)
}

// SaveServarr inserts or updates an instance; when it is the default of its kind the others are cleared.
func (s *Store) SaveServarr(ctx context.Context, in *ServarrInstance) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		existing := new(ServarrInstance)
		err := tx.NewSelect().Model(existing).Where("id = ?", in.ID).Scan(ctx)
		switch {
		case errors.Is(err, sql.ErrNoRows):
			n, err := tx.NewSelect().Model((*ServarrInstance)(nil)).Where("kind = ?", in.Kind).Count(ctx)
			if err != nil {
				return err
			}
			if n == 0 {
				in.IsDefault = 1 // first instance of a kind is the default
			}
			in.CreatedAt = time.Now().Unix()
			row, err := s.sealServarr(in)
			if err != nil {
				return err
			}
			if _, err := tx.NewInsert().Model(row).Exec(ctx); err != nil {
				return err
			}
		case err != nil:
			return err
		default:
			in.CreatedAt = existing.CreatedAt
			row, err := s.sealServarr(in)
			if err != nil {
				return err
			}
			if _, err := tx.NewUpdate().Model(row).WherePK().Exec(ctx); err != nil {
				return err
			}
		}
		if in.IsDefault == 1 {
			_, err = tx.NewUpdate().Model((*ServarrInstance)(nil)).Set("is_default = 0").
				Where("kind = ?", in.Kind).Where("id <> ?", in.ID).Exec(ctx)
			return err
		}
		return nil
	})
}

func (s *Store) DeleteServarr(ctx context.Context, id string) error {
	_, err := s.DB.NewDelete().Model((*ServarrInstance)(nil)).Where("id = ?", id).Exec(ctx)
	return err
}

// ---- requests -----------------------------------------------------------------------------

// RequestFilter narrows ListRequests. Empty fields are ignored.
type RequestFilter struct {
	RequestedBy string
	Statuses    []string
	MediaType   string
	TMDBID      int64
	// Unwatched keeps what is available but its requester never watched.
	Unwatched  bool
	Take, Skip int
}

// unwatchedByRequester: the requester has no play of the title, neither in the synced history nor
// in the plays copied from Playback Reporting. Imported requests have no requester and never match.
const unwatchedByRequester = `?TableAlias.status = 'available' AND ?TableAlias.requested_by <> '' ` +
	`AND NOT EXISTS (SELECT 1 FROM watch_history h WHERE h.user_id = ?TableAlias.requested_by AND h.media_type = ?TableAlias.media_type AND h.tmdb_id = ?TableAlias.tmdb_id) ` +
	`AND NOT EXISTS (SELECT 1 FROM watch_events e WHERE e.user_id = ?TableAlias.requested_by AND e.media_type = ?TableAlias.media_type AND e.tmdb_id = ?TableAlias.tmdb_id AND e.seconds >= 60)`

func (s *Store) CreateRequest(ctx context.Context, r *Request, seasons []int) error {
	now := time.Now().Unix()
	r.CreatedAt, r.UpdatedAt = now, now
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		if _, err := tx.NewInsert().Model(r).Exec(ctx); err != nil {
			return err
		}
		if len(seasons) == 0 {
			return nil
		}
		rows := make([]RequestSeason, len(seasons))
		for i, n := range seasons {
			rows[i] = RequestSeason{RequestID: r.ID, SeasonNumber: n}
		}
		_, err := tx.NewInsert().Model(&rows).Exec(ctx)
		return err
	})
}

// ReplaceRequestSeasons swaps the seasons of a request (a TMDB-numbered request translated to Sonarr's numbering).
func (s *Store) ReplaceRequestSeasons(ctx context.Context, id string, seasons []int) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		if _, err := tx.NewDelete().Model((*RequestSeason)(nil)).Where("request_id = ?", id).Exec(ctx); err != nil {
			return err
		}
		if len(seasons) == 0 {
			return nil
		}
		rows := make([]RequestSeason, len(seasons))
		for i, n := range seasons {
			rows[i] = RequestSeason{RequestID: id, SeasonNumber: n}
		}
		_, err := tx.NewInsert().Model(&rows).Exec(ctx)
		return err
	})
}

func (s *Store) GetRequest(ctx context.Context, id string) (*Request, error) {
	r := new(Request)
	err := s.DB.NewSelect().Model(r).Where("id = ?", id).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return r, err
}

func (s *Store) UpdateRequest(ctx context.Context, r *Request) error {
	r.UpdatedAt = time.Now().Unix()
	_, err := s.DB.NewUpdate().Model(r).WherePK().Exec(ctx)
	return err
}

// UpdateRequestIf is UpdateRequest applied only while the stored status is still one of from, so a
// change made meanwhile (the library closing the request, another decision) is not overwritten. It
// reports whether the row was written.
func (s *Store) UpdateRequestIf(ctx context.Context, r *Request, from ...string) (bool, error) {
	r.UpdatedAt = time.Now().Unix()
	res, err := s.DB.NewUpdate().Model(r).WherePK().Where("status IN (?)", bun.In(from)).Exec(ctx)
	if err != nil {
		return false, err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		return true, nil
	}
	// MySQL does not count a row that matched but whose values did not change: tell that apart from a
	// lost race (the row no longer has one of the expected statuses).
	cur, err := s.GetRequest(ctx, r.ID)
	if errors.Is(err, ErrNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return cur.Status == r.Status && slices.Contains(from, cur.Status), nil
}

func (s *Store) DeleteRequest(ctx context.Context, id string) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		if _, err := tx.NewDelete().Model((*RequestSeason)(nil)).Where("request_id = ?", id).Exec(ctx); err != nil {
			return err
		}
		if _, err := tx.NewDelete().Model((*RequestEvent)(nil)).Where("request_id = ?", id).Exec(ctx); err != nil {
			return err
		}
		_, err := tx.NewDelete().Model((*Request)(nil)).Where("id = ?", id).Exec(ctx)
		return err
	})
}

func (s *Store) ListRequests(ctx context.Context, f RequestFilter) ([]Request, int, error) {
	var rows []Request
	q := s.DB.NewSelect().Model(&rows).Order("created_at DESC")
	if f.RequestedBy != "" {
		q = q.Where("requested_by = ?", f.RequestedBy)
	}
	if len(f.Statuses) > 0 {
		q = q.Where("status IN (?)", bun.In(f.Statuses))
	}
	if f.Unwatched {
		q = q.Where(unwatchedByRequester)
	}
	if f.MediaType != "" {
		q = q.Where("media_type = ?", f.MediaType)
	}
	if f.TMDBID != 0 {
		q = q.Where("tmdb_id = ?", f.TMDBID)
	}
	if f.Take > 0 {
		q = q.Limit(int64(f.Take)).Offset(int64(f.Skip))
	}
	total, err := q.ScanAndCount(ctx)
	return rows, int(total), err
}

func (s *Store) RequestSeasons(ctx context.Context, ids []string) (map[string][]int, error) {
	out := map[string][]int{}
	if len(ids) == 0 {
		return out, nil
	}
	var rows []RequestSeason
	if err := s.DB.NewSelect().Model(&rows).Where("request_id IN (?)", bun.In(ids)).Order("season_number").Scan(ctx); err != nil {
		return nil, err
	}
	for _, r := range rows {
		out[r.RequestID] = append(out[r.RequestID], r.SeasonNumber)
	}
	return out, nil
}

// RequestCounts returns the number of requests per status (optionally for one user).
func (s *Store) RequestCounts(ctx context.Context, userID string) (map[string]int, error) {
	var rows []struct {
		Status string `bun:"status"`
		N      int    `bun:"n"`
	}
	q := s.DB.NewSelect().Model((*Request)(nil)).ColumnExpr("status").ColumnExpr("COUNT(*) AS n").Group("status")
	if userID != "" {
		q = q.Where("requested_by = ?", userID)
	}
	if err := q.Scan(ctx, &rows); err != nil {
		return nil, err
	}
	out := map[string]int{}
	for _, r := range rows {
		out[r.Status] = r.N
	}
	return out, nil
}

// InFlightRequests are approved requests that were really sent to Radarr/Sonarr.
func (s *Store) InFlightRequests(ctx context.Context) ([]Request, error) {
	var rows []Request
	return rows, s.DB.NewSelect().Model(&rows).Where("status = ?", StatusApproved).Where("sent_at > 0").Scan(ctx)
}

// UnsentOpenRequests returns the requests waiting to be fulfilled that Radarr/Sonarr does not track for
// Tipsarr: pending, or approved but never sent (dry-run).
func (s *Store) UnsentOpenRequests(ctx context.Context) ([]Request, error) {
	var rows []Request
	return rows, s.DB.NewSelect().Model(&rows).
		Where("status = ? OR (status = ? AND sent_at = 0)", StatusPending, StatusApproved).Scan(ctx)
}

// MarkRequestAvailable turns a request available only if it is still pending or approved but unsent, so
// a concurrent decline or delete is never overwritten and a request just sent to Radarr/Sonarr is left
// to the poll. It reports whether the row changed.
func (s *Store) MarkRequestAvailable(ctx context.Context, id string, at int64) (bool, error) {
	res, err := s.DB.NewUpdate().Model((*Request)(nil)).
		Set("status = ?", StatusAvailable).Set("available_at = ?", at).Set("updated_at = ?", time.Now().Unix()).
		Where("id = ?", id).Where("status = ? OR (status = ? AND sent_at = 0)", StatusPending, StatusApproved).Exec(ctx)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n == 1, err
}

// UserNames maps user ids to display names.
func (s *Store) UserNames(ctx context.Context, ids []string) (map[string]string, error) {
	out := map[string]string{}
	if len(ids) == 0 {
		return out, nil
	}
	var rows []User
	if err := s.DB.NewSelect().Model(&rows).Column("id", "name").Where("id IN (?)", bun.In(ids)).Scan(ctx); err != nil {
		return nil, err
	}
	for _, u := range rows {
		out[u.ID] = u.Name
	}
	return out, nil
}

// ---- webhooks -------------------------------------------------------------------------------

func (s *Store) ListWebhooks(ctx context.Context) ([]Webhook, error) {
	var rows []Webhook
	if err := s.DB.NewSelect().Model(&rows).Order("created_at").Scan(ctx); err != nil {
		return nil, err
	}
	for i := range rows {
		if err := s.openWebhook(&rows[i]); err != nil {
			return nil, err
		}
	}
	return rows, nil
}

func (s *Store) GetWebhook(ctx context.Context, id string) (*Webhook, error) {
	w := new(Webhook)
	err := s.DB.NewSelect().Model(w).Where("id = ?", id).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	return w, s.openWebhook(w)
}

func (s *Store) SaveWebhook(ctx context.Context, w *Webhook) error {
	row, err := s.sealWebhook(w)
	if err != nil {
		return err
	}
	res, err := s.DB.NewUpdate().Model(row).Column("name", "url", "secret", "events", "enabled", "preset", "template", "headers", "auth_type", "auth_username", "auth_secret", "per_recipient").WherePK().Exec(ctx)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		return nil
	}
	w.CreatedAt = time.Now().Unix()
	row.CreatedAt = w.CreatedAt
	_, err = s.DB.NewInsert().Model(row).Exec(ctx)
	return err
}

func (s *Store) DeleteWebhook(ctx context.Context, id string) error {
	_, err := s.DB.NewDelete().Model((*Webhook)(nil)).Where("id = ?", id).Exec(ctx)
	return err
}

// ActiveRequestStatuses maps TMDB id -> "pending" | "approved" for titles with an active request.
func (s *Store) ActiveRequestStatuses(ctx context.Context, mediaType string, ids []int) (map[int]string, error) {
	out := map[int]string{}
	if len(ids) == 0 {
		return out, nil
	}
	var rows []Request
	if err := s.DB.NewSelect().Model(&rows).Column("tmdb_id", "status").
		Where("media_type = ?", mediaType).Where("tmdb_id IN (?)", bun.In(ids)).
		Where("status IN (?)", bun.In([]string{StatusPending, StatusApproved})).Scan(ctx); err != nil {
		return nil, err
	}
	for _, r := range rows {
		out[int(r.TMDBID)] = r.Status
	}
	return out, nil
}

// ActiveRequestedSeasons lists the seasons of a show covered by an active (pending or approved) request.
func (s *Store) ActiveRequestedSeasons(ctx context.Context, tmdbID int) (map[int]bool, error) {
	var nums []int
	if err := s.DB.NewSelect().TableExpr("request_seasons AS rs").ColumnExpr("rs.season_number").
		Join("JOIN requests AS r ON r.id = rs.request_id").
		Where("r.media_type = 'tv'").Where("r.tmdb_id = ?", tmdbID).
		Where("r.status IN (?)", bun.In([]string{StatusPending, StatusApproved})).Scan(ctx, &nums); err != nil {
		return nil, err
	}
	out := make(map[int]bool, len(nums))
	for _, n := range nums {
		out[n] = true
	}
	return out, nil
}

// RequestsAwaitingAlert lists requests that turned available but whose alert has not been handled.
func (s *Store) RequestsAwaitingAlert(ctx context.Context) ([]Request, error) {
	var rows []Request
	return rows, s.DB.NewSelect().Model(&rows).Where("status = ?", StatusAvailable).Where("notified_at = 0").Where("available_at > 0").Scan(ctx)
}

// MarkRequestAlerted records that the alert of a request was sent (or deliberately skipped).
func (s *Store) MarkRequestAlerted(ctx context.Context, id string, at int64) error {
	_, err := s.DB.NewUpdate().Model((*Request)(nil)).Set("notified_at = ?", at).Where("id = ?", id).Exec(ctx)
	return err
}

// RequestSeasonRows returns the season rows of one request, ordered by season.
func (s *Store) RequestSeasonRows(ctx context.Context, id string) ([]RequestSeason, error) {
	var rows []RequestSeason
	return rows, s.DB.NewSelect().Model(&rows).Where("request_id = ?", id).Order("season_number").Scan(ctx)
}

// MarkSeasonDone stamps a season as complete once; it reports whether this call was the one that did it.
func (s *Store) MarkSeasonDone(ctx context.Context, id string, season int, at int64) (bool, error) {
	res, err := s.DB.NewUpdate().Model((*RequestSeason)(nil)).Set("done_at = ?", at).
		Where("request_id = ?", id).Where("season_number = ?", season).Where("done_at = 0").Exec(ctx)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

// MarkSeasonsAlerted records that the alert of these seasons was handled.
func (s *Store) MarkSeasonsAlerted(ctx context.Context, id string, seasons []int, at int64) error {
	if len(seasons) == 0 {
		return nil
	}
	_, err := s.DB.NewUpdate().Model((*RequestSeason)(nil)).Set("notified_at = ?", at).
		Where("request_id = ?", id).Where("season_number IN (?)", bun.In(seasons)).Exec(ctx)
	return err
}

// SeasonsAwaitingAlert lists complete seasons of requests that are still in flight whose alert is due.
func (s *Store) SeasonsAwaitingAlert(ctx context.Context) ([]RequestSeason, error) {
	var rows []RequestSeason
	err := s.DB.NewRaw(`SELECT rs.request_id, rs.season_number, rs.done_at, rs.notified_at FROM request_seasons rs
		JOIN requests r ON r.id = rs.request_id WHERE r.status = ? AND rs.done_at > 0 AND rs.notified_at = 0`, StatusApproved).Scan(ctx, &rows)
	return rows, err
}
