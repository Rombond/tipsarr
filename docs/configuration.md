# Configuration and admin settings

Everything below is done in the interface by an admin. Secrets (API keys, passwords) are write-only: once saved they
are never shown again.

## First configuration

1. **Settings → API keys**: a TMDB API key (v3) or read-access token (v4), and a Jellyfin API key.
2. **Settings → Jellyfin links**: the public Jellyfin address for "Play" buttons.
3. **Radarr / Sonarr**: add the instances, see [installation](installation.md#radarr-and-sonarr).
4. **Box office**: choose the regions (e.g. `US,GB,FR`), then run the `boxoffice-refresh` job once (Jobs page).
5. Optional: [webhooks](notifications.md), [push notifications](push-notifications.md),
   [single sign-on](authentication.md), Jellyfin webhook, LDAP profile pictures, read-only [API key](api.md).

## TheTVDB

Sonarr and TMDB number the seasons of some shows differently, and Sonarr only lists the episodes of shows it tracks.
Tipsarr therefore reads seasons and episodes from [TheTVDB](https://thetvdb.com) first, in the numbering Sonarr uses,
tracked or not. Nothing to set up: Tipsarr comes with its project key.

- Titles and synopses are in your language, then in English, then in the show's original language.
- For a show Sonarr tracks, the season list, "available" and "monitored" still come from Sonarr. TMDB and IMDb scores
  stay on episodes that match TMDB's.
- Answers are kept for 24 hours. When TheTVDB does not answer, Tipsarr uses what it kept, then Sonarr and TMDB, and tries
  again after 5 minutes.
- **Settings → Connections → TheTVDB** shows its state. "Key refused" means TheTVDB blocked the key: people see no error,
  only Sonarr's and TMDB's data. Update Tipsarr, or enter another project key there (or in `TIPSARR_TVDB_API_KEY`). A
  refused key is tried again every 6 hours.
- `TIPSARR_TVDB=false` turns it off: this server then never contacts TheTVDB.

## Users

People appear when they first sign in, or all at once with Users → Import from Jellyfin. A Jellyfin administrator is
always a Tipsarr admin. A user disabled or deleted in Jellyfin can no longer sign in.

## Permissions

Each person has a set of rights (the bit values are the same as Seerr's, so a mask can be copied across):

| Group | Rights |
|---|---|
| Admin tools | manage settings, manage users |
| Requests | request (movies, shows), request 4K (movies, shows), choose the folder, see everyone's requests, manage requests (approve, decline, edit, no limit) |
| Auto-approve | auto-approve (movies, shows), auto-approve 4K (movies, shows) |
| Issues | report issues, see everyone's issues, manage issues |
| Discover | search adult content |

"Search adult content" is Tipsarr's own right (Seerr has no counterpart). TMDB hides titles flagged adult from its
search, and that flag is set by the community, sometimes on mainstream erotic dramas. With this right, the search
filters show an "Adult content" choice; it is off by default on every search, and matching titles carry an "18+" badge.
The public demo never shows adult titles.

Admins can do everything. The rights and request limits of people who sign in for the first time are set under
Users → Defaults for new people.

## Request limits

Users → a person → Request limits: a number of movies and of TV show seasons per number of days. Empty = the default,
`0` = no limit. A show request counts its seasons, but one request never costs more than the whole limit, so a
long show can always be asked for. People with "manage requests" have no limit.

## Recommendations from other accounts

Users → Recommendations: a person's suggestions can also use the watch history of other accounts (for example a shared
household account). Their watched titles are hidden; only the person's own "not interested" list applies.

## Requests: quality and folder

Everyone can choose the quality profile when requesting. The folder choice is shown to people with the "choose the
folder" right (and admins); Settings → Folder choice can give it to everyone. Whatever is not chosen uses the
Radarr/Sonarr defaults.

Radarr/Sonarr instances: the connection test reaches LAN addresses but refuses loopback (`127.0.0.1`, `localhost`)
and link-local addresses; use the container name or LAN address. Changing the host of an instance asks for the API
key again (the saved key is only ever sent to the host it was saved for).

## Import from Radarr and Sonarr

Settings → Import: titles Radarr and Sonarr already monitor but have not downloaded appear in Requests as approved, so
everyone can follow them. The `servarr-import` job runs every hour.
They keep the quality profile and root folder Radarr or Sonarr has for them. While a title downloads, Tipsarr
follows a profile or folder changed in Radarr or Sonarr.

## Profile pictures from LDAP

Settings → Profile pictures from LDAP: address (`ldap://host:3890` for LLDAP), a read-only bind account and the users'
base DN. Tipsarr reads `jpegPhoto` where `uid` equals the Jellyfin username (cached 12 hours). "Import from Jellyfin"
copies the settings from Jellyfin's LDAP plugin. An uploaded picture takes priority. Pictures larger than 4096 × 4096 pixels (16 MP) or 5 MB are refused.

## Jobs

| Job | Every | |
|---|---|---|
| `library-sync` | 6 h | Jellyfin library (availability) |
| `history-sync` | 1 h | watch history (suggestions, stats) |
| `playback-sync` | 1 h | Playback Reporting data, if the plugin is installed |
| `request-poll` | 15 s | progress of requests in Radarr/Sonarr |
| `servarr-import` | 1 h | import from Radarr/Sonarr |
| `boxoffice-refresh` | 12 h | box-office charts |
| `imdb-ratings` | 24 h | IMDb ratings for shows and episodes (needs a TMDB API key; off in demo mode, or with `TIPSARR_IMDB_RATINGS=false`) |
| `teaser-pool`, `trailer-files-sync`, `ytdlp-update` | | Teasers, only when enabled |
| `housekeeping` | 1 h | expired sessions and cache |

## Dry-run

The Settings status card shows whether dry-run is on. Dry-run is set by the `TIPSARR_DRY_RUN` environment variable
only, not in the interface, so a click cannot turn it off by accident.
