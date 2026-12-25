package store

import (
	"context"
	"strconv"

	"github.com/uptrace/bun"
)

// ReplaceSuggestions swaps all suggestion rows (and their items) of one user atomically.
func (s *Store) ReplaceSuggestions(ctx context.Context, userID string, rows []SuggestionRow, items []SuggestionItem) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		var old []string
		if err := tx.NewSelect().Model((*SuggestionRow)(nil)).Column("id").Where("user_id = ?", userID).Scan(ctx, &old); err != nil {
			return err
		}
		if len(old) > 0 {
			if _, err := tx.NewDelete().Model((*SuggestionItem)(nil)).Where("row_id IN (?)", bun.In(old)).Exec(ctx); err != nil {
				return err
			}
			if _, err := tx.NewDelete().Model((*SuggestionRow)(nil)).Where("user_id = ?", userID).Exec(ctx); err != nil {
				return err
			}
		}
		if err := chunk(rows, func(c []SuggestionRow) error {
			_, err := tx.NewInsert().Model(&c).Exec(ctx)
			return err
		}); err != nil {
			return err
		}
		return chunk(items, func(c []SuggestionItem) error {
			_, err := tx.NewInsert().Model(&c).Exec(ctx)
			return err
		})
	})
}

// SuggestionRows returns a user's rows (ordered) and their items grouped by row id (ordered). It is one query on
// purpose: ReplaceSuggestions gives new ids, so with two a rebuild in between left rows without items.
func (s *Store) SuggestionRows(ctx context.Context, userID string) ([]SuggestionRow, map[string][]SuggestionItem, error) {
	var all []struct {
		SuggestionRow `bun:",extend"`

		ItemPos     int    `bun:"item_pos"` // -1: the row has no item
		MediaType   string `bun:"media_type"`
		TMDBID      int64  `bun:"tmdb_id"`
		Title       string `bun:"title"`
		PosterPath  string `bun:"poster_path"`
		ReleaseDate string `bun:"release_date"`
		VoteTenths  int    `bun:"vote_tenths"`
		Overview    string `bun:"overview"`
	}
	err := s.DB.NewSelect().TableExpr("suggestion_rows AS r").
		Join("LEFT JOIN suggestion_items AS i ON i.row_id = r.id").
		ColumnExpr("r.*").
		ColumnExpr("COALESCE(i.pos, -1) AS item_pos, COALESCE(i.media_type, '') AS media_type, COALESCE(i.tmdb_id, 0) AS tmdb_id").
		ColumnExpr("COALESCE(i.title, '') AS title, COALESCE(i.poster_path, '') AS poster_path, COALESCE(i.release_date, '') AS release_date").
		ColumnExpr("COALESCE(i.vote_tenths, 0) AS vote_tenths, COALESCE(i.overview, '') AS overview").
		Where("r.user_id = ?", userID).OrderExpr("r.position, r.id, i.pos").Scan(ctx, &all)
	if err != nil {
		return nil, nil, err
	}
	var rows []SuggestionRow
	items := map[string][]SuggestionItem{}
	for _, a := range all {
		if len(rows) == 0 || rows[len(rows)-1].ID != a.ID {
			rows = append(rows, a.SuggestionRow)
		}
		if a.ItemPos >= 0 {
			items[a.ID] = append(items[a.ID], SuggestionItem{RowID: a.ID, Pos: a.ItemPos, MediaType: a.MediaType, TMDBID: a.TMDBID,
				Title: a.Title, PosterPath: a.PosterPath, ReleaseDate: a.ReleaseDate, VoteTenths: a.VoteTenths, Overview: a.Overview})
		}
	}
	return rows, items, nil
}

// WatchedSet returns "type:tmdb" keys for everything a user has watched.
func (s *Store) WatchedSet(ctx context.Context, userID string) (map[string]bool, error) {
	var rows []WatchHistory
	if err := s.DB.NewSelect().Model(&rows).Column("media_type", "tmdb_id").Where("user_id = ?", userID).Scan(ctx); err != nil {
		return nil, err
	}
	out := make(map[string]bool, len(rows))
	for _, r := range rows {
		out[WatchKey(r.MediaType, r.TMDBID)] = true
	}
	return out, nil
}

func WatchKey(mediaType string, tmdbID int64) string {
	return mediaType + ":" + strconv.FormatInt(tmdbID, 10)
}

// GlobalHistorySeeds returns the titles watched by the most users on the server (ties: most
// recent first). It seeds suggestions for users who have no history of their own.
func (s *Store) GlobalHistorySeeds(ctx context.Context, limit int) ([]WatchHistory, error) {
	var rows []struct {
		MediaType string `bun:"media_type"`
		TMDBID    int64  `bun:"tmdb_id"`
		Last      int64  `bun:"last"`
	}
	err := s.DB.NewSelect().Model((*WatchHistory)(nil)).
		ColumnExpr("media_type").ColumnExpr("tmdb_id").ColumnExpr("MAX(last_played_at) AS last").
		Group("media_type", "tmdb_id").
		OrderExpr("COUNT(DISTINCT user_id) DESC, MAX(last_played_at) DESC").
		Limit(int64(limit)).Scan(ctx, &rows)
	if err != nil {
		return nil, err
	}
	out := make([]WatchHistory, len(rows))
	for i, r := range rows {
		out[i] = WatchHistory{MediaType: r.MediaType, TMDBID: r.TMDBID, LastPlayedAt: r.Last}
	}
	return out, nil
}

// LibraryTitle returns the Jellyfin title of a library item ("" if unknown).
func (s *Store) LibraryTitle(ctx context.Context, mediaType string, tmdbID int64) string {
	var t string
	_ = s.DB.NewSelect().Model((*LibraryItem)(nil)).Column("title").
		Where("media_type = ?", mediaType).Where("tmdb_id = ?", tmdbID).Scan(ctx, &t)
	return t
}

// LibraryJellyfinID returns the Jellyfin item id of a library title ("" if unknown).
func (s *Store) LibraryJellyfinID(ctx context.Context, mediaType string, tmdbID int64) string {
	var id string
	_ = s.DB.NewSelect().Model((*LibraryItem)(nil)).Column("jellyfin_id").
		Where("media_type = ?", mediaType).Where("tmdb_id = ?", tmdbID).Scan(ctx, &id)
	return id
}

// HasHistory reports whether a user has any watched title stored.
func (s *Store) HasHistory(ctx context.Context, userID string) (bool, error) {
	n, err := s.DB.NewSelect().Model((*WatchHistory)(nil)).Where("user_id = ?", userID).Limit(1).Count(ctx)
	return n > 0, err
}
