package tvdb

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

// fake serves a show whose original language is Japanese: S1 (2 episodes) and S2 (1), on two pages for the whole list.
func fake(t *testing.T) (*httptest.Server, *atomic.Int32, *atomic.Bool) {
	logins, expired := &atomic.Int32{}, &atomic.Bool{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/login" {
			buf := make([]byte, 200)
			n, _ := r.Body.Read(buf)
			if !strings.Contains(string(buf[:n]), `"good"`) {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			expired.Store(false)
			fmt.Fprintf(w, `{"data":{"token":"tok%d"}}`, logins.Add(1))
			return
		}
		if expired.Load() || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer tok") {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		ep := func(season, n int, name, overview, tr string) string {
			return fmt.Sprintf(`{"seasonNumber":%d,"number":%d,"name":%s,"overview":%s,"aired":"200%d-01-0%d","runtime":24,"image":null,"nameTranslations":%s,"overviewTranslations":null}`, season, n, name, overview, season, n, tr)
		}
		page := func(next string, eps ...string) {
			fmt.Fprintf(w, `{"data":{"series":{"originalLanguage":"jpn"},"episodes":[%s]},"links":{"next":%s}}`, strings.Join(eps, ","), next)
		}
		tr := `["jpn","eng","fra"]`
		s11, s12, s21 := ep(1, 1, `"ja1"`, `"jao1"`, tr), ep(1, 2, `"ja2"`, `null`, tr), ep(2, 1, `"ja3"`, `null`, `["jpn"]`)
		second := r.URL.Query().Get("page") == "1"
		switch {
		case r.URL.Path == "/series/7/episodes/default" && r.URL.Query().Get("season") == "1":
			page("null", s12, s11)
		case r.URL.Path == "/series/7/episodes/default" && r.URL.Query().Get("season") == "2":
			page("null", s21)
		case r.URL.Path == "/series/7/episodes/default" && !second:
			page(`"x"`, s11)
		case r.URL.Path == "/series/7/episodes/default":
			page("null", s12, s21)
		case r.URL.Path == "/series/7/episodes/default/eng":
			page("null", ep(1, 1, `"en1"`, `"eno1"`, "null"), ep(1, 2, `"en2"`, `"eno2"`, "null"))
		case r.URL.Path == "/series/7/episodes/default/fra" && !second:
			page(`"x"`, ep(1, 1, `"fr1"`, `null`, "null"))
		case r.URL.Path == "/series/7/episodes/default/fra":
			page("null", ep(1, 2, `null`, `null`, "null"))
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(srv.Close)
	return srv, logins, expired
}

func TestSeasonEpisodesLanguages(t *testing.T) {
	srv, logins, expired := fake(t)
	c, ctx := New(srv.URL), context.Background()
	for _, tc := range []struct{ lang, n1, o1, n2, o2 string }{
		{"fr-FR", "fr1", "eno1", "en2", "eno2"}, // French, then English
		{"", "en1", "eno1", "en2", "eno2"},
		{"xx", "en1", "eno1", "en2", "eno2"},
		{"ja", "ja1", "jao1", "ja2", ""},
	} {
		eps, err := c.SeasonEpisodes(ctx, "good", 7, 1, tc.lang)
		if err != nil || len(eps) != 2 || eps[0].Number != 1 {
			t.Fatalf("%q = %+v %v", tc.lang, eps, err)
		}
		if got := [4]string{eps[0].Name, eps[0].Overview, eps[1].Name, eps[1].Overview}; got != [4]string{tc.n1, tc.o1, tc.n2, tc.o2} {
			t.Errorf("%q texts = %v", tc.lang, got)
		}
	}
	if logins.Load() != 1 {
		t.Fatalf("logins = %d, the token must be kept", logins.Load())
	}
	expired.Store(true)
	if eps, err := c.SeasonEpisodes(ctx, "good", 7, 2, "fr"); err != nil || len(eps) != 1 || eps[0].Name != "ja3" || logins.Load() != 2 {
		t.Fatalf("expired token: %+v %v, logins %d", eps, err, logins.Load())
	}
}

func TestSeasonsAndErrors(t *testing.T) {
	srv, _, _ := fake(t)
	c, ctx := New(srv.URL), context.Background()
	s, err := c.Seasons(ctx, "good", 7)
	if err != nil || len(s) != 2 || s[0] != (Season{1, 2, "2001-01-01"}) || s[1] != (Season{2, 1, "2002-01-01"}) {
		t.Fatalf("seasons = %+v %v", s, err)
	}
	if _, err := c.Seasons(ctx, "good", 8); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown show: %v", err)
	}
	if err := c.CheckKey(ctx, "bad"); !errors.Is(err, ErrInvalidKey) {
		t.Fatalf("bad key: %v", err)
	}
	if err := New("http://127.0.0.1:1").CheckKey(ctx, "SECRET"); err == nil || errors.Is(err, ErrInvalidKey) || strings.Contains(err.Error(), "SECRET") {
		t.Fatalf("unreachable: %v", err)
	}
}

func TestImageFile(t *testing.T) {
	for _, u := range []string{
		DefaultImageURL + "/episodes/263365/4648316.jpg",
		DefaultImageURL + "/v4/episode/155071/screencap/63bb5a37e5344.jpg",
	} {
		if back, ok := ImageURL("", ImageFile(u)); !ok || back != u {
			t.Errorf("%s -> %q -> %q", u, ImageFile(u), back)
		}
	}
	for _, u := range []string{"", "https://x/banners/other/1.jpg", DefaultImageURL + "/episodes/1/../2.jpg"} {
		if f := ImageFile(u); f != "" {
			t.Errorf("%q -> %q", u, f)
		}
	}
	for _, f := range []string{"abcdef.jpg", "tvdb_x_1_2.jpg", "tvdb_e_a_2.jpg"} {
		if _, ok := ImageURL("", f); ok {
			t.Errorf("%q accepted", f)
		}
	}
}
