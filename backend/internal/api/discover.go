package api

import (
	"context"
	"errors"
	"github.com/Rombond/tipsarr/backend/internal/ratings"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"github.com/Rombond/tipsarr/backend/internal/media"
	"github.com/Rombond/tipsarr/backend/internal/perms"
	"github.com/danielgtaylor/huma/v2"
)

type PageParam struct {
	Page int `query:"page" minimum:"1" maximum:"500" default:"1" doc:"Page number"`
}

type listOutput struct{ Body *media.List }

func prefs(ctx context.Context) (media.Opts, error) {
	u, err := requireUser(ctx)
	if err != nil {
		return media.Opts{}, err
	}
	return media.Opts{Language: u.Language, Region: u.Region}, nil
}

// mediaErr maps service errors onto HTTP errors.
func mediaErr(err error) error {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, media.ErrNotConfigured):
		return fail(503, "tmdb_not_configured", "TMDB API key is not configured (admin: Settings)")
	case errors.Is(err, media.ErrNotFound):
		return fail(404, "not_found", "not found")
	default:
		slog.Warn("TMDB request failed", "err", err)
		return fail(502, "tmdb_failed", "TMDB request failed")
	}
}

func registerDiscover(api huma.API, d Deps) {
	sec := []map[string][]string{{"session": {}}, {"bearer": {}}}
	errs := []int{http.StatusUnauthorized, http.StatusBadGateway, http.StatusServiceUnavailable}

	huma.Register(api, huma.Operation{
		OperationID: "discoverTrending", Method: http.MethodGet, Path: "/discover/trending",
		Summary: "Trending movies and shows this week", Tags: []string{"discover"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *PageParam) (*listOutput, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		l, err := d.Media.Trending(ctx, o, in.Page)
		return &listOutput{Body: l}, mediaErr(err)
	})

	type discoverIn struct {
		PageParam
		Genre   int `query:"genre" minimum:"0" maximum:"1000000" doc:"TMDB genre id"`
		Keyword int `query:"keyword" minimum:"0" maximum:"100000000" doc:"TMDB keyword (tag) id"`
	}
	for t, path := range map[string]string{"movie": "/discover/movies", "tv": "/discover/tv"} {
		t, path := t, path
		huma.Register(api, huma.Operation{
			OperationID: "discover_" + t, Method: http.MethodGet, Path: path,
			Summary: "Popular " + t + " titles, optionally by genre", Tags: []string{"discover"}, Security: sec, Errors: errs,
		}, func(ctx context.Context, in *discoverIn) (*listOutput, error) {
			o, err := prefs(ctx)
			if err != nil {
				return nil, err
			}
			l, err := d.Media.Discover(ctx, o, t, in.Genre, in.Keyword, in.Page)
			return &listOutput{Body: l}, mediaErr(err)
		})
	}

	huma.Register(api, huma.Operation{
		OperationID: "discoverUpcoming", Method: http.MethodGet, Path: "/discover/upcoming",
		Summary: "Upcoming movies", Tags: []string{"discover"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *PageParam) (*listOutput, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		l, err := d.Media.Upcoming(ctx, o, in.Page)
		return &listOutput{Body: l}, mediaErr(err)
	})

	type typeIn struct {
		Type string `path:"type" enum:"movie,tv"`
	}
	huma.Register(api, huma.Operation{
		OperationID: "discoverGenres", Method: http.MethodGet, Path: "/discover/genres/{type}",
		Summary: "Genre list", Tags: []string{"discover"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *typeIn) (*struct{ Body []media.Genre }, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		g, err := d.Media.Genres(ctx, o, in.Type)
		return &struct{ Body []media.Genre }{g}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "keyword", Method: http.MethodGet, Path: "/discover/keywords/{id}",
		Summary: "One tag (keyword) by id", Tags: []string{"discover"}, Security: sec, Errors: append(errs, http.StatusNotFound),
	}, func(ctx context.Context, in *struct {
		ID int `path:"id" minimum:"1"`
	}) (*struct{ Body *media.Keyword }, error) {
		k, err := d.Media.Keyword(ctx, in.ID)
		return &struct{ Body *media.Keyword }{k}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "search", Method: http.MethodGet, Path: "/search",
		Summary: "Search movies, shows and people", Tags: []string{"discover"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *struct {
		PageParam
		Query string `query:"q" required:"true" minLength:"1" maxLength:"200"`
		Tags  bool   `query:"tags" doc:"Also look for titles carrying a matching tag (slower; for the results page)"`
		Adult bool   `query:"adult" doc:"Include titles flagged adult on TMDB. Needs the searchAdult permission; ignored without it and on the demo server"`
	}) (*struct{ Body *media.SearchResult }, error) {
		u, err := requireUser(ctx)
		if err != nil {
			return nil, err
		}
		o := media.Opts{Language: u.Language, Region: u.Region}
		o.Adult = in.Adult && !d.Demo && u.Can(perms.SearchAdult)
		r, err := d.Media.Search(ctx, o, in.Query, in.Page, in.Tags)
		return &struct{ Body *media.SearchResult }{r}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "movieRatings", Method: http.MethodGet, Path: "/media/movie/{id}/ratings",
		Summary:     "IMDb, Metacritic and Rotten Tomatoes scores of a movie",
		Description: "From Radarr; Rotten Tomatoes' own search fills in when Radarr has no Rotten Tomatoes score. Empty when nothing is found.",
		Tags:        []string{"media"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *struct {
		ID int `path:"id" minimum:"1"`
	}) (*struct{ Body ratings.MovieScores }, error) {
		if _, err := requireUser(ctx); err != nil {
			return nil, err
		}
		title, year := "", 0
		if det, err := d.Media.Detail(ctx, media.Opts{}, "movie", in.ID); err == nil {
			title, year = det.Title, yearOf(det.ReleaseDate)
		}
		return &struct{ Body ratings.MovieScores }{d.Ratings.Movie(ctx, in.ID, title, year, true)}, nil
	})

	huma.Register(api, huma.Operation{
		OperationID: "showRatings", Method: http.MethodGet, Path: "/media/tv/{id}/ratings",
		Summary:     "Rotten Tomatoes and IMDb scores of a show",
		Description: "Radarr only knows movies, so shows get Rotten Tomatoes' own search, plus the IMDb rating imported by the imdb-ratings job from the IMDb datasets (licence: personal, non-commercial use). Empty when nothing is found.",
		Tags:        []string{"media"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *struct {
		ID int `path:"id" minimum:"1"`
	}) (*struct{ Body ratings.MovieScores }, error) {
		if _, err := requireUser(ctx); err != nil {
			return nil, err
		}
		det, err := d.Media.Detail(ctx, media.Opts{}, "tv", in.ID)
		if err != nil {
			return &struct{ Body ratings.MovieScores }{}, nil
		}
		body := d.Ratings.Show(ctx, in.ID, det.Title, yearOf(det.ReleaseDate))
		if d.IMDB != nil {
			if sc, tconst, ok := d.IMDB.ShowScore(ctx, int64(in.ID)); ok {
				body.IMDb = &ratings.Score{Value: sc.Value, Votes: int(sc.Votes)}
				body.IMDbURL = "https://www.imdb.com/title/" + tconst
			}
		}
		return &struct{ Body ratings.MovieScores }{body}, nil
	})

	huma.Register(api, huma.Operation{
		OperationID: "moviesRatings", Method: http.MethodGet, Path: "/ratings/movies",
		Summary:     "Scores of several movies at once, for the posters of a page",
		Description: "`ids` is a comma-separated list of TMDB ids (at most 40). Movies whose scores are not ready within a few seconds are left out; ask again later.",
		Tags:        []string{"media"}, Security: sec, Errors: errs,
	}, func(ctx context.Context, in *struct {
		IDs    string `query:"ids" required:"true" maxLength:"400"`
		Source string `query:"source" enum:"tmdb,imdb,metacritic,rottenTomatoes," doc:"The score the posters show; Rotten Tomatoes' own search is only asked for rottenTomatoes"`
	}) (*struct {
		Body map[string]ratings.MovieScores
	}, error) {
		if _, err := requireUser(ctx); err != nil {
			return nil, err
		}
		var ids []int
		for _, f := range strings.Split(in.IDs, ",") {
			if n, err := strconv.Atoi(strings.TrimSpace(f)); err == nil && n > 0 {
				ids = append(ids, n)
			}
		}
		out := map[string]ratings.MovieScores{}
		for id, sc := range d.Ratings.Movies(ctx, ids, in.Source == "rottenTomatoes") {
			out[strconv.Itoa(id)] = sc
		}
		return &struct {
			Body map[string]ratings.MovieScores
		}{out}, nil
	})

	huma.Register(api, huma.Operation{
		OperationID: "mediaDetail", Method: http.MethodGet, Path: "/media/{type}/{id}",
		Summary: "Movie or show details with cast, recommendations and similar titles", Tags: []string{"media"},
		Security: sec, Errors: append(errs, http.StatusNotFound),
	}, func(ctx context.Context, in *struct {
		Type string `path:"type" enum:"movie,tv"`
		ID   int    `path:"id" minimum:"1"`
	}) (*struct{ Body *media.Detail }, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		o.Seasons = true // TV seasons numbered like Sonarr (TVDB)
		r, err := d.Media.Detail(ctx, o, in.Type, in.ID)
		if err == nil {
			d.Requests.Annotate(ctx, r) // what Radarr/Sonarr already monitor
		}
		return &struct{ Body *media.Detail }{r}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "tvSeason", Method: http.MethodGet, Path: "/media/tv/{id}/seasons/{season}",
		Summary: "Episodes of a season", Description: "`season` follows the numbering of the show's detail (`seasonNumbering`): Sonarr's (TVDB) when it can tell. A season no source can list yet has no episodes.", Tags: []string{"media"}, Security: sec, Errors: append(errs, http.StatusNotFound),
	}, func(ctx context.Context, in *struct {
		ID     int `path:"id" minimum:"1"`
		Season int `path:"season" minimum:"0"`
	}) (*struct{ Body *media.SeasonDetail }, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		r, err := d.Requests.SeasonDetail(ctx, o, in.ID, in.Season) // season numbered like Sonarr, episodes marked
		return &struct{ Body *media.SeasonDetail }{r}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "person", Method: http.MethodGet, Path: "/person/{id}",
		Summary: "Person with credits", Tags: []string{"media"}, Security: sec, Errors: append(errs, http.StatusNotFound),
	}, func(ctx context.Context, in *struct {
		ID int `path:"id" minimum:"1"`
	}) (*struct{ Body *media.PersonDetail }, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		r, err := d.Media.PersonDetail(ctx, o, in.ID)
		return &struct{ Body *media.PersonDetail }{r}, mediaErr(err)
	})

	huma.Register(api, huma.Operation{
		OperationID: "collection", Method: http.MethodGet, Path: "/collection/{id}",
		Summary: "Movie collection", Tags: []string{"media"}, Security: sec, Errors: append(errs, http.StatusNotFound),
	}, func(ctx context.Context, in *struct {
		ID int `path:"id" minimum:"1"`
	}) (*struct{ Body *media.CollectionDetail }, error) {
		o, err := prefs(ctx)
		if err != nil {
			return nil, err
		}
		r, err := d.Media.Collection(ctx, o, in.ID)
		return &struct{ Body *media.CollectionDetail }{r}, mediaErr(err)
	})
}

// yearOf reads the year of a TMDB date ("2026-03-05"); 0 when unknown.
func yearOf(date string) int {
	if len(date) < 4 {
		return 0
	}
	y, _ := strconv.Atoi(date[:4])
	return y
}
