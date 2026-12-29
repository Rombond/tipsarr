package store

import (
	"context"
	"database/sql"
	"errors"

	"github.com/uptrace/bun"
)

// Kinds of SeerrID.
const (
	SeerrUser    = "user"
	SeerrRequest = "request"
	SeerrIssue   = "issue"
	SeerrComment = "comment"
)

// firstSeerrID leaves the low numbers free: Seerr clients take user 1 for the server's owner.
const firstSeerrID = 1001

// SeerrID is the integer a Seerr client knows one of our ids by.
type SeerrID struct {
	bun.BaseModel `bun:"table:seerr_ids"`

	Num  int64  `bun:"num,pk"`
	Kind string `bun:"kind"`
	Ref  string `bun:"ref"`
}

// SeerrNums returns the number of each ref, giving one to those that have none yet. Empty refs are left out.
func (s *Store) SeerrNums(ctx context.Context, kind string, refs []string) (map[string]int64, error) {
	s.seerrMu.Lock() // two requests numbering the same new id would collide
	defer s.seerrMu.Unlock()
	out := map[string]int64{}
	var want []string
	for _, r := range refs {
		if r != "" {
			want = append(want, r)
		}
	}
	if len(want) == 0 {
		return out, nil
	}
	var rows []SeerrID
	if err := s.DB.NewSelect().Model(&rows).Where("kind = ?", kind).Where("ref IN (?)", bun.In(want)).Scan(ctx); err != nil {
		return nil, err
	}
	for _, r := range rows {
		out[r.Ref] = r.Num
	}
	var added []SeerrID
	for _, ref := range want {
		if out[ref] != 0 {
			continue
		}
		if len(added) == 0 {
			var last int64
			if err := s.DB.NewSelect().Model((*SeerrID)(nil)).ColumnExpr("COALESCE(MAX(num), 0)").Scan(ctx, &last); err != nil {
				return nil, err
			}
			added = append(added, SeerrID{Num: max(last+1, firstSeerrID), Kind: kind, Ref: ref})
		} else {
			added = append(added, SeerrID{Num: added[len(added)-1].Num + 1, Kind: kind, Ref: ref})
		}
		out[ref] = added[len(added)-1].Num
	}
	if len(added) > 0 {
		if _, err := s.DB.NewInsert().Model(&added).Exec(ctx); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// SeerrRef is the id behind a number; ErrNotFound when it was never given out.
func (s *Store) SeerrRef(ctx context.Context, kind string, num int64) (string, error) {
	var row SeerrID
	err := s.DB.NewSelect().Model(&row).Where("num = ?", num).Where("kind = ?", kind).Scan(ctx)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrNotFound
	}
	return row.Ref, err
}
