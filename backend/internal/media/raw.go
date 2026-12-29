package media

import (
	"bytes"
	"context"
	"encoding/json"
	"net/url"
	"time"
)

// Raw returns TMDB's own answer for a path, through the cache, in the person's language. It is for the
// Seerr-compatible API, whose shapes are TMDB's: everything else uses the typed methods.
func (s *Service) Raw(ctx context.Context, o Opts, path string, q url.Values, detail bool) (any, error) {
	if q == nil {
		q = url.Values{}
	}
	q.Set("language", o.lang())
	ttl := time.Duration(ttlList)
	if detail {
		ttl = ttlDetail
		q.Set("include_video_language", videoLanguages(o.lang()))
	} else if o.Region != "" {
		q.Set("region", o.Region)
	}
	body, err := s.fetch(ctx, path, q, ttl)
	if err != nil {
		return nil, err
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.UseNumber() // ids and money stay as TMDB wrote them
	var v any
	err = dec.Decode(&v)
	return v, err
}
