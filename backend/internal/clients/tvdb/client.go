// Package tvdb is a thin read-only client for TheTVDB v4 API. TheTVDB gives keys to projects,
// not to the people running them, so Tipsarr ships its own.
package tvdb

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	DefaultBaseURL  = "https://api4.thetvdb.com/v4"
	DefaultImageURL = "https://artworks.thetvdb.com/banners"

	// ProjectKey is Tipsarr's own key. It is public on purpose (this repository is): it only reads metadata. If TheTVDB
	// ever blocks it, servers go back to Sonarr and TMDB until a release brings a new one.
	ProjectKey = "ef9cf2bd-eedf-466c-be18-d2264e23103d"

	tokenTTL     = 7 * 24 * time.Hour // TheTVDB tokens last a month
	maxPages     = 40                 // 500 episodes each
	maxBodyBytes = 16 << 20
)

var (
	ErrNotFound   = errors.New("tvdb: not found")
	ErrInvalidKey = errors.New("tvdb: API key refused")
)

type Client struct {
	baseURL string
	http    *http.Client

	mu      sync.Mutex
	key     string // the key token was obtained with
	token   string
	tokenAt time.Time
}

func New(baseURL string) *Client {
	if baseURL == "" {
		baseURL = DefaultBaseURL
	}
	return &Client{baseURL: strings.TrimRight(baseURL, "/"), http: &http.Client{Timeout: 15 * time.Second}}
}

// Episode is one episode in the official (aired) order, the one Sonarr follows.
type Episode struct {
	Number   int    `json:"number"`
	Name     string `json:"name"`
	Overview string `json:"overview"`
	Aired    string `json:"aired"`
	Runtime  int    `json:"runtime"`
	Image    string `json:"image"`
}

type rawEpisode struct {
	Episode
	Season               int      `json:"seasonNumber"`
	NameTranslations     []string `json:"nameTranslations"`
	OverviewTranslations []string `json:"overviewTranslations"`
}

type episodePage struct {
	Data struct {
		Series struct {
			OriginalLanguage string `json:"originalLanguage"`
		} `json:"series"`
		Episodes []rawEpisode `json:"episodes"`
	} `json:"data"`
	Links struct {
		Next string `json:"next"`
	} `json:"links"`
}

// CheckKey signs in with the key: ErrInvalidKey when TheTVDB refuses it.
func (c *Client) CheckKey(ctx context.Context, key string) error {
	_, err := c.login(ctx, key)
	return err
}

// SeasonEpisodes lists the episodes of one season, by number. Texts are in lang (ISO 639-1, "fr" or "fr-FR"),
// then English, then the show's original language.
func (c *Client) SeasonEpisodes(ctx context.Context, key string, seriesID, season int, lang string) ([]Episode, error) {
	var raws []rawEpisode
	original := ""
	for page := 0; page < maxPages; page++ {
		var p episodePage
		q := url.Values{"page": {strconv.Itoa(page)}, "season": {strconv.Itoa(season)}}
		if err := c.get(ctx, key, fmt.Sprintf("/series/%d/episodes/default", seriesID), q, &p); err != nil {
			return nil, err
		}
		original = p.Data.Series.OriginalLanguage
		for _, e := range p.Data.Episodes {
			if e.Season == season {
				raws = append(raws, e)
			}
		}
		if p.Links.Next == "" {
			break
		}
	}

	// Best language last: each one overwrites the texts it has.
	want := []string{"eng"}
	if l := iso3(lang); l != "eng" {
		want = append(want, l)
	}
	if i := slices.Index(want, original); i >= 0 {
		want = want[i+1:] // the plain list is already in this language
	}
	for _, l := range want {
		if !slices.ContainsFunc(raws, func(e rawEpisode) bool {
			return slices.Contains(e.NameTranslations, l) || slices.Contains(e.OverviewTranslations, l)
		}) {
			continue
		}
		texts, err := c.translations(ctx, key, seriesID, season, l)
		if err != nil {
			return nil, err
		}
		for i := range raws {
			t := texts[raws[i].Number]
			if t.Name != "" {
				raws[i].Name = t.Name
			}
			if t.Overview != "" {
				raws[i].Overview = t.Overview
			}
		}
	}

	out := make([]Episode, 0, len(raws))
	for _, e := range raws {
		out = append(out, e.Episode)
	}
	slices.SortFunc(out, func(a, b Episode) int { return a.Number - b.Number })
	return out, nil
}

// Season is one season of the official order: how many episodes it has and when the first one aired.
type Season struct {
	Number     int    `json:"number"`
	Episodes   int    `json:"episodes"`
	FirstAired string `json:"firstAired"`
}

// Seasons lists the seasons of a show (specials are 0), counted from its whole episode list.
func (c *Client) Seasons(ctx context.Context, key string, seriesID int) ([]Season, error) {
	by := map[int]*Season{}
	for page := 0; page < maxPages; page++ {
		var p episodePage
		q := url.Values{"page": {strconv.Itoa(page)}}
		if err := c.get(ctx, key, fmt.Sprintf("/series/%d/episodes/default", seriesID), q, &p); err != nil {
			return nil, err
		}
		for _, e := range p.Data.Episodes {
			s := by[e.Season]
			if s == nil {
				s = &Season{Number: e.Season}
				by[e.Season] = s
			}
			s.Episodes++
			if e.Aired != "" && (s.FirstAired == "" || e.Aired < s.FirstAired) {
				s.FirstAired = e.Aired
			}
		}
		if p.Links.Next == "" {
			break
		}
	}
	out := make([]Season, 0, len(by))
	for _, s := range by {
		out = append(out, *s)
	}
	slices.SortFunc(out, func(a, b Season) int { return a.Number - b.Number })
	return out, nil
}

// translations reads the texts of one season in one language. TheTVDB ignores the season filter here and lists the
// whole show ordered by season, so reading stops once the season is past.
func (c *Client) translations(ctx context.Context, key string, seriesID, season int, lang string) (map[int]Episode, error) {
	out := map[int]Episode{}
	for page := 0; page < maxPages; page++ {
		var p episodePage
		q := url.Values{"page": {strconv.Itoa(page)}}
		if err := c.get(ctx, key, fmt.Sprintf("/series/%d/episodes/default/%s", seriesID, lang), q, &p); err != nil {
			return nil, err
		}
		for _, e := range p.Data.Episodes {
			if e.Season == season {
				out[e.Number] = e.Episode
			}
		}
		if n := len(p.Data.Episodes); p.Links.Next == "" || n == 0 || p.Data.Episodes[n-1].Season > season {
			break
		}
	}
	return out, nil
}

// get performs an authenticated GET; a refused token is renewed once.
func (c *Client) get(ctx context.Context, key, path string, q url.Values, out any) error {
	for attempt := 0; ; attempt++ {
		token, err := c.tokenFor(ctx, key)
		if err != nil {
			return err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+path+"?"+q.Encode(), nil)
		if err != nil {
			return err
		}
		req.Header.Set("Authorization", "Bearer "+token)
		status, err := c.do(req, out)
		if status == http.StatusUnauthorized && attempt == 0 {
			c.forget(token)
			continue
		}
		return err
	}
}

func (c *Client) tokenFor(ctx context.Context, key string) (string, error) {
	c.mu.Lock()
	token := c.token
	ok := token != "" && c.key == key && time.Since(c.tokenAt) < tokenTTL
	c.mu.Unlock()
	if ok {
		return token, nil
	}
	return c.login(ctx, key)
}

func (c *Client) forget(token string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.token == token {
		c.token = ""
	}
}

func (c *Client) login(ctx context.Context, key string) (string, error) {
	body, err := json.Marshal(map[string]string{"apikey": key})
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/login", bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	var r struct {
		Data struct {
			Token string `json:"token"`
		} `json:"data"`
	}
	if _, err := c.do(req, &r); err != nil {
		return "", err
	}
	if r.Data.Token == "" {
		return "", errors.New("tvdb: no token in the login answer")
	}
	c.mu.Lock()
	c.key, c.token, c.tokenAt = key, r.Data.Token, time.Now()
	c.mu.Unlock()
	return r.Data.Token, nil
}

func (c *Client) do(req *http.Request, out any) (int, error) {
	req.Header.Set("Accept", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return 0, fmt.Errorf("tvdb unreachable: %w", err)
	}
	defer resp.Body.Close()
	switch {
	case resp.StatusCode == http.StatusNotFound:
		return resp.StatusCode, ErrNotFound
	case resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden: // unknown, expired or blocked
		return resp.StatusCode, ErrInvalidKey
	case resp.StatusCode >= 300:
		return resp.StatusCode, fmt.Errorf("tvdb returned HTTP %d", resp.StatusCode)
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxBodyBytes)).Decode(out); err != nil {
		return resp.StatusCode, fmt.Errorf("tvdb: bad answer: %w", err)
	}
	return resp.StatusCode, nil
}

// iso3 gives TheTVDB's language code for the languages people pick in Tipsarr; English for any other.
func iso3(lang string) string {
	base, _, _ := strings.Cut(strings.ToLower(lang), "-")
	if l, ok := map[string]string{
		"fr": "fra", "de": "deu", "es": "spa", "it": "ita", "pt": "por", "nl": "nld", "ja": "jpn", "ko": "kor",
		"zh": "zho", "ru": "rus", "pl": "pol", "sv": "swe", "da": "dan", "no": "nor", "nb": "nor", "fi": "fin",
		"cs": "ces", "hu": "hun", "tr": "tur", "el": "ell", "he": "heb", "ar": "ara", "uk": "ukr", "ro": "ron",
	}[base]; ok {
		return l
	}
	return "eng"
}

// ---- episode images ---------------------------------------------------------------------------

// Episode images are served by the same proxy as TMDB's (/images/tmdb/{size}/{file}), so every app shows them
// unchanged. Only TheTVDB's two known layouts get a file name; the name maps back to a fixed address.
var (
	imageOldRe = regexp.MustCompile(`/banners/episodes/(\d{1,12})/(\d{1,12})\.(jpg|png)$`)
	imageV4Re  = regexp.MustCompile(`/banners/v4/episode/(\d{1,12})/screencap/([0-9a-f]{6,32})\.(jpg|png)$`)
	fileRe     = regexp.MustCompile(`^tvdb_(e|v)_(\d{1,12})_([0-9a-f]{1,32})\.(jpg|png)$`)
)

// ImageFile is the proxy file name of an episode image, "" for an address it does not know.
func ImageFile(address string) string {
	if m := imageOldRe.FindStringSubmatch(address); m != nil {
		return "tvdb_e_" + m[1] + "_" + m[2] + "." + m[3]
	}
	if m := imageV4Re.FindStringSubmatch(address); m != nil {
		return "tvdb_v_" + m[1] + "_" + m[2] + "." + m[3]
	}
	return ""
}

// ImageURL is the address behind a proxy file name; ok=false when the name is not one of ImageFile's.
func ImageURL(base, file string) (address string, ok bool) {
	m := fileRe.FindStringSubmatch(file)
	if m == nil {
		return "", false
	}
	if base == "" {
		base = DefaultImageURL
	}
	if m[1] == "e" {
		return fmt.Sprintf("%s/episodes/%s/%s.%s", base, m[2], m[3], m[4]), true
	}
	return fmt.Sprintf("%s/v4/episode/%s/screencap/%s.%s", base, m[2], m[3], m[4]), true
}
