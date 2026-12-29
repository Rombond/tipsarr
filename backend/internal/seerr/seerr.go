// Package seerr translates between Tipsarr and the API of Seerr (Overseerr, Jellyseerr), so media players that know
// Seerr can use Tipsarr: field names, numeric statuses, media ids and TMDB filters. It holds no state and calls
// nothing; the handlers are in internal/api/seerr.go.
//
// The shapes follow Seerr's API (https://github.com/seerr-team/seerr, MIT).
package seerr

import (
	"encoding/json"
	"net/url"
	"sort"
	"strings"
	"time"

	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/store"
)

// Obj is a JSON object.
type Obj = map[string]any

// Media statuses (mediaInfo.status).
const (
	MediaUnknown    = 1
	MediaPending    = 2
	MediaProcessing = 3
	MediaPartial    = 4
	MediaAvailable  = 5
)

// IssueKinds are Tipsarr's issue kinds by Seerr's issue type (1 to 4).
var IssueKinds = []string{"video", "audio", "subtitles", "other"}

// MediaID is the id a Seerr client uses for a title Seerr tracks. Tipsarr has no such record: the TMDB id and the
// type are packed in the number.
func MediaID(mediaType string, tmdbID int) int {
	if mediaType == "tv" {
		return tmdbID*2 + 1
	}
	return tmdbID * 2
}

// ParseMediaID reads a MediaID back.
func ParseMediaID(id int) (mediaType string, tmdbID int) {
	if id%2 == 1 {
		return "tv", id / 2
	}
	return "movie", id / 2
}

// RequestStatus is Seerr's number for a request status.
func RequestStatus(s string) int {
	switch s {
	case store.StatusApproved:
		return 2
	case store.StatusDeclined:
		return 3
	case store.StatusFailed:
		return 4
	case store.StatusAvailable:
		return 5
	}
	return 1
}

// ItemStatus is the media status of a title in a list.
func ItemStatus(it media.Item) int {
	switch {
	case it.Availability == media.AvailabilityPartial,
		// lists only know that a show is in the library: with a request still open, some of it is missing
		it.Availability == media.AvailabilityAvailable && it.Type == "tv" && it.RequestStatus != "":
		return MediaPartial
	case it.Availability == media.AvailabilityAvailable:
		return MediaAvailable
	case it.RequestStatus == store.StatusApproved:
		return MediaProcessing
	case it.RequestStatus == store.StatusPending:
		return MediaPending
	}
	return MediaUnknown
}

// SeasonStatus is the media status of one season; requestStatus is the show's.
func SeasonStatus(sn media.Season, requestStatus string) int {
	switch {
	case sn.Complete():
		return MediaAvailable
	case sn.LibraryEpisodes > 0:
		return MediaPartial
	case sn.Requested && requestStatus == store.StatusPending:
		return MediaPending
	case sn.Requested, sn.Monitored:
		return MediaProcessing
	}
	return MediaUnknown
}

// Time writes unix seconds the way Seerr does.
func Time(unix int64) string { return time.Unix(unix, 0).UTC().Format("2006-01-02T15:04:05.000Z") }

// Camel renames the keys of a decoded TMDB answer from snake_case to Seerr's camelCase, at every depth. The iso_…
// codes keep their name, as in Seerr.
func Camel(v any) any {
	switch x := v.(type) {
	case map[string]any:
		out := make(Obj, len(x))
		for k, c := range x {
			out[camelKey(k)] = Camel(c)
		}
		return out
	case []any:
		out := make([]any, len(x))
		for i, c := range x {
			out[i] = Camel(c)
		}
		return out
	}
	return v
}

func camelKey(k string) string {
	if strings.HasPrefix(k, "iso_") {
		return k
	}
	parts := strings.Split(k, "_")
	for i := 1; i < len(parts); i++ {
		if parts[i] != "" {
			parts[i] = strings.ToUpper(parts[i][:1]) + parts[i][1:]
		}
	}
	return strings.Join(parts, "")
}

// DetailAppend is the append_to_response Details needs.
func DetailAppend(mediaType string) string {
	if mediaType == "tv" {
		return "credits,external_ids,videos,keywords,content_ratings,watch/providers"
	}
	return "credits,external_ids,videos,keywords,release_dates,watch/providers"
}

// Details reshapes a TMDB movie or show into Seerr's.
func Details(raw Obj) Obj {
	out := Obj{}
	for k, v := range raw {
		switch k {
		case "release_dates":
			out["releases"] = v // Seerr hands these two over untouched
		case "content_ratings":
			out["contentRatings"] = v
		case "belongs_to_collection":
			if v != nil {
				out["collection"] = Camel(v)
			}
		case "videos":
			out["relatedVideos"] = videos(v)
		case "keywords":
			out["keywords"] = keywords(v)
		case "watch/providers":
			out["watchProviders"] = watchProviders(v)
		default:
			out[camelKey(k)] = Camel(v)
		}
	}
	return out
}

func list(v any, key string) []any {
	m, _ := v.(Obj)
	l, _ := m[key].([]any)
	return l
}

func videos(v any) []any {
	out := []any{}
	for _, e := range list(v, "results") {
		m, ok := e.(Obj)
		if !ok {
			continue
		}
		key, _ := m["key"].(string)
		site, _ := m["site"].(string)
		o := Obj{"site": site, "key": key, "name": m["name"], "size": m["size"], "type": m["type"]}
		if site == "YouTube" {
			o["url"] = "https://www.youtube.com/watch?v=" + url.QueryEscape(key)
		}
		out = append(out, o)
	}
	return out
}

func keywords(v any) []any {
	out := []any{}
	return append(append(out, list(v, "keywords")...), list(v, "results")...) // movies, shows
}

func watchProviders(v any) []any {
	m, _ := v.(Obj)
	byRegion, _ := m["results"].(Obj)
	regions := make([]string, 0, len(byRegion))
	for r := range byRegion {
		regions = append(regions, r)
	}
	sort.Strings(regions)
	out := []any{}
	for _, r := range regions {
		m, _ := byRegion[r].(Obj)
		o := Obj{"iso_3166_1": r, "link": m["link"]}
		for _, kind := range []string{"flatrate", "buy"} {
			ps := []any{}
			for _, e := range list(m, kind) {
				if p, ok := e.(Obj); ok {
					ps = append(ps, Obj{"id": p["provider_id"], "name": p["provider_name"], "logoPath": p["logo_path"], "displayPriority": p["display_priority"]})
				}
			}
			o[kind] = ps
		}
		out = append(out, o)
	}
	return out
}

// Int reads a number of a decoded answer.
func Int(v any) int {
	n, _ := v.(json.Number)
	i, _ := n.Int64()
	return int(i)
}

// discoverParams are Seerr's discover filters and TMDB's names for them.
var discoverParams = map[string]string{
	"sortBy": "sort_by", "genre": "with_genres", "studio": "with_companies", "network": "with_networks",
	"keywords": "with_keywords", "excludeKeywords": "without_keywords", "language": "with_original_language", "status": "with_status",
	"voteAverageGte": "vote_average.gte", "voteAverageLte": "vote_average.lte",
	"voteCountGte": "vote_count.gte", "voteCountLte": "vote_count.lte",
	"withRuntimeGte": "with_runtime.gte", "withRuntimeLte": "with_runtime.lte",
	"primaryReleaseDateGte": "primary_release_date.gte", "primaryReleaseDateLte": "primary_release_date.lte",
	"firstAirDateGte": "first_air_date.gte", "firstAirDateLte": "first_air_date.lte",
	"watchRegion": "watch_region", "watchProviders": "with_watch_providers",
}

// DiscoverQuery turns the filters of a Seerr discover call into TMDB's. Unknown ones are dropped.
func DiscoverQuery(in url.Values) url.Values {
	out := url.Values{"sort_by": {"popularity.desc"}, "include_adult": {"false"}}
	for k, name := range discoverParams {
		if v := in.Get(k); v != "" {
			out.Set(name, v)
		}
	}
	return out
}
