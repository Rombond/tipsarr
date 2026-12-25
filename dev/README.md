# Local test environment

Runs the real Tipsarr server on this machine against fake Jellyfin, TMDB, Radarr, Sonarr and box-office services, so
you can try the web app, the iOS simulator and the Android emulator without touching the NAS.

    dev/run.sh            start (the first run builds, starts and fills it with data)
    dev/run.sh --reset    wipe the data and start fresh
    dev/stop.sh           stop everything

Open the web app at http://localhost:8088. In the iOS simulator use `http://localhost:8088` as the server address; in the
Android emulator use `http://10.0.2.2:8088`.

Accounts (password `test` for all):

| account | what it tests |
|---|---|
| alice | admin: everything, settings, the Users page and permissions |
| bob | default rights, 3 movies per 7 days (2 used), pending, failed and declined requests, watchlist and hidden titles |
| carol | request manager (not an admin): approves requests, sees everyone's, no limit |
| dave | movies only (no shows), 1 movie per day (unused), can report issues |
| erin | default rights, no watch history at all: the account to map to another one (history sources) |

Things to know:

- Requests you approve "download" on a clock: about 8 seconds waiting, then a movie downloads for about 80 seconds (a
  show season by season, about 30 seconds each), then it is available. The availability alert is held until the library
  shows the title or 10 minutes pass.
- Movie 50 is refused by the fake Radarr, so requesting it ends as a failed request.
- Saga 3 (collection 703) is the saga to try requests on: movies 7 to 9 are in the library, 31 to 34 are missing from it and never requested, and 120 has no release date yet, so the request-missing sheet and the quota refusals can be tried.
- The catalogue is made up: 120 movies, 40 shows, 15 people, with French titles when the language is French.
- The fakes live in `backend/cmd/devenv`; the server finds them through `TIPSARR_TMDB_URL`, `TIPSARR_TMDB_IMAGE_URL`
  and `TIPSARR_BOXOFFICE_URL` (unset = the real services). TheTVDB has no fake: `TIPSARR_TVDB=false`.
- `TIPSARR_FAKE_TRAILER=dQw4w9WgXcQ dev/run.sh` makes every trailer that real YouTube video, to try playback (the default keys are made up and do not play).
- Trailer files (Teasers tab): the fake resolver on 18102 "downloads" a small sample video (`backend/cmd/devenv/testdata/sample.mp4`, 360p, 4 s) into `dev/.data/trailers`, one at a time. `dev/run.sh --reset` seeds the feature as on (resolver `http://127.0.0.1:18102`, key `dev-resolver-key`); an older data folder keeps its settings, so reset once to get it. Knobs for the fake: `DEVENV_RESOLVER_DELAY` (seconds per download, default 4), `DEVENV_RESOLVER_FAIL` (0 to 1, share of keys that fail for good). Without the resolver settings the Teasers tab is hidden and `GET /teasers` answers 404 `teasers_disabled`.
- Fixed ports: 8088 Tipsarr, 18096 Jellyfin, 18097 TMDB, 18098 images, 18099 Radarr, 18100 Sonarr, 18101 box office, 18102 trailer resolver.
