package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"

	"github.com/uptrace/bun"
)

// The IMDb ratings imported by the imdb-ratings job (internal/imdb), from the IMDb non-commercial
// datasets. Only the shows Tipsarr cares about are kept, so these tables stay a few MB.

// IMDBShow caches the TMDB → IMDb id mapping for one show; tconst "" means TMDB had no IMDb id
// when checked_at was recorded.
type IMDBShow struct {
	bun.BaseModel `bun:"table:imdb_shows"`

	TMDBID    int64  `bun:"tmdb_id,pk"`
	TConst    string `bun:"tconst"`
	CheckedAt int64  `bun:"checked_at"` // unix
}

// IMDBRating is one row of title.ratings.tsv.gz: the average rating and the number of votes of a
// title (a series or an episode).
type IMDBRating struct {
	bun.BaseModel `bun:"table:imdb_ratings"`

	TConst string  `bun:"tconst,pk"`
	Rating float64 `bun:"rating"`
	Votes  int64   `bun:"votes"`
}

// IMDBEpisode is one row of title.episode.tsv.gz, kept only for the shows Tipsarr cares about.
type IMDBEpisode struct {
	bun.BaseModel `bun:"table:imdb_episodes"`

	TConst  string `bun:"tconst,pk"`
	Parent  string `bun:"parent"`
	Season  int    `bun:"season"`
	Episode int    `bun:"episode"`
}

// ShowTMDBIDs returns the TMDB ids of the shows Tipsarr cares about: the ones in the Jellyfin
// library, the ones requested, and the ones on someone's watchlist.
func (s *Store) ShowTMDBIDs(ctx context.Context) ([]int64, error) {
	var ids []int64
	if err := s.DB.NewSelect().Model((*LibraryItem)(nil)).Column("tmdb_id").
		Where("media_type = ?", "tv").Scan(ctx, &ids); err != nil {
		return nil, err
	}
	var reqIDs []int64
	if err := s.DB.NewSelect().Model((*Request)(nil)).ColumnExpr("DISTINCT tmdb_id").
		Where("media_type = ?", "tv").Scan(ctx, &reqIDs); err != nil {
		return nil, err
	}
	var markIDs []int64
	if err := s.DB.NewSelect().Model((*UserMark)(nil)).ColumnExpr("DISTINCT tmdb_id").
		Where("kind = ? AND media_type = ?", MarkWatchlist, "tv").Scan(ctx, &markIDs); err != nil {
		return nil, err
	}
	seen := make(map[int64]bool, len(ids)+len(reqIDs)+len(markIDs))
	out := make([]int64, 0, len(ids)+len(reqIDs)+len(markIDs))
	for _, id := range append(append(ids, reqIDs...), markIDs...) {
		if id <= 0 || seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, id)
	}
	return out, nil
}

// GetIMDBShow returns the cached TMDB → IMDb mapping of a show (ok=false when there is none).
func (s *Store) GetIMDBShow(ctx context.Context, tmdbID int64) (IMDBShow, bool, error) {
	var row IMDBShow
	err := s.DB.NewSelect().Model(&row).Where("tmdb_id = ?", tmdbID).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return IMDBShow{}, false, nil
	}
	return row, err == nil, err
}

// SaveIMDBShow replaces the cached mapping of a show.
func (s *Store) SaveIMDBShow(ctx context.Context, row IMDBShow) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		if _, err := tx.NewDelete().Model((*IMDBShow)(nil)).Where("tmdb_id = ?", row.TMDBID).Exec(ctx); err != nil {
			return err
		}
		_, err := tx.NewInsert().Model(&row).Exec(ctx)
		return err
	})
}

// IMDBRatingFor returns the rating of one IMDb title (ok=false when unknown).
func (s *Store) IMDBRatingFor(ctx context.Context, tconst string) (IMDBRating, bool, error) {
	var row IMDBRating
	err := s.DB.NewSelect().Model(&row).Where("tconst = ?", tconst).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return IMDBRating{}, false, nil
	}
	return row, err == nil, err
}

// AllIMDBEpisodes returns every imported episode row (only the shows Tipsarr cares about are in
// the table). Used when the episodes dataset did not change since the last import.
func (s *Store) AllIMDBEpisodes(ctx context.Context) ([]IMDBEpisode, error) {
	var rows []IMDBEpisode
	err := s.DB.NewSelect().Model(&rows).OrderExpr("parent, season, episode").Scan(ctx)
	return rows, err
}

// AllIMDBRatings returns every imported rating row (series and episodes).
func (s *Store) AllIMDBRatings(ctx context.Context) ([]IMDBRating, error) {
	var rows []IMDBRating
	err := s.DB.NewSelect().Model(&rows).Scan(ctx)
	return rows, err
}

// seasonEpisode is one episode of a season with its IMDb rating, if IMDb rated it.
type seasonEpisode struct {
	Episode int      `bun:"episode"`
	Rating  *float64 `bun:"rating"`
	Votes   *int64   `bun:"votes"`
}

// IMDBSeasonEpisodes returns the episodes of one season of a show, with the rating of the ones
// IMDb rated. The count includes the unrated ones: the caller compares it with the episode count
// it shows, and only matches when both agree — a season split differently must stay blank rather
// than rate the wrong episode.
func (s *Store) IMDBSeasonEpisodes(ctx context.Context, parent string, season int) ([]seasonEpisode, error) {
	var rows []seasonEpisode
	err := s.DB.NewSelect().
		TableExpr("imdb_episodes AS e").
		Column("e.episode").
		ColumnExpr("r.rating AS rating").
		ColumnExpr("r.votes AS votes").
		Join("LEFT JOIN imdb_ratings AS r ON r.tconst = e.tconst").
		Where("e.parent = ? AND e.season = ?", parent, season).
		Order("e.episode").
		Scan(ctx, &rows)
	return rows, err
}

// ReplaceIMDBData swaps the whole imported dataset (ratings and episodes) in one transaction:
// a failed import never leaves a half-written table.
func (s *Store) ReplaceIMDBData(ctx context.Context, ratings []IMDBRating, episodes []IMDBEpisode) error {
	return s.DB.RunInTx(ctx, nil, func(ctx context.Context, tx bun.Tx) error {
		if _, err := tx.NewDelete().Model((*IMDBRating)(nil)).Where("1 = 1").Exec(ctx); err != nil {
			return err
		}
		if _, err := tx.NewDelete().Model((*IMDBEpisode)(nil)).Where("1 = 1").Exec(ctx); err != nil {
			return err
		}
		for i := 0; i < len(ratings); i += 500 {
			end := min(i+500, len(ratings))
			batch := ratings[i:end]
			if _, err := tx.NewInsert().Model(&batch).Exec(ctx); err != nil {
				return fmt.Errorf("imdb_ratings: %w", err)
			}
		}
		for i := 0; i < len(episodes); i += 500 {
			end := min(i+500, len(episodes))
			batch := episodes[i:end]
			if _, err := tx.NewInsert().Model(&batch).Exec(ctx); err != nil {
				return fmt.Errorf("imdb_episodes: %w", err)
			}
		}
		return nil
	})
}
