# FAQ and troubleshooting

**I approved a request and nothing appears in Radarr/Sonarr.**
Dry-run is on by default. Settings shows "Dry-run on"; the log says what would have been sent. Set
`TIPSARR_DRY_RUN=false` and restart the container.

**Everything is "not available" although the title is in Jellyfin.**
Save a Jellyfin API key, then run `library-sync` on the Jobs page. Add the Jellyfin webhook for instant updates
([installation](installation.md#jellyfin)).

**A show has more (or fewer) seasons than on TMDB.**
Seasons follow Sonarr's numbering (TVDB), the one Sonarr and your Jellyfin folders use. Some shows are split
differently on TMDB: Bleach is 2 seasons on TMDB and 17 on TVDB. Tipsarr takes the season list from Sonarr and keeps
TMDB for posters, synopsis and cast; a season with a TMDB match keeps its TMDB name and poster. Episodes come from
[TheTVDB](configuration.md#thetvdb) first. While TheTVDB cannot be used, a season that appears only on TVDB shows its
episodes once Sonarr tracks the show. When neither Sonarr nor TheTVDB answers, or the show has no TVDB id, Tipsarr
falls back to the TMDB seasons. An episode count of 0 in the API means unknown.

**A show was requested for some seasons: how do I get the others?**
Request the show again. A request covers only its own seasons, so the Request button stays available while some
season is neither in the library, monitored by Sonarr nor already requested. "Every season" then asks only for the
missing ones, and the new request goes through approval and request limits like any other. Choosing a season that
another active request already covers is refused.

**No posters, no search results.**
The TMDB key is missing or wrong (Settings → API keys). Tipsarr must reach `api.themoviedb.org` and
`image.tmdb.org`.

**Request progress or the live updates freeze behind nginx.**
Add `proxy_buffering off;` for `/api/v1/events` (Server-Sent Events).

**Login loops or the session is lost behind a reverse proxy.**
The proxy must send `X-Forwarded-Proto` and `X-Forwarded-Host`. If Tipsarr is served only over HTTPS, set
`TIPSARR_COOKIE_SECURE=true`.

**Single sign-on says no account matches.**
The provider's `preferred_username` (or the configured username claim) must equal a Jellyfin username exactly, case
included, and a Jellyfin API key must be
saved. Use `/login?password=1` to sign in with a password meanwhile. See [authentication](authentication.md).

**Single sign-on fails with a connection error.**
The Tipsarr container itself must reach the provider's address (Docker networking, internal DNS, TLS certificate).

**The "Play" button opens the wrong address.**
Set the public Jellyfin address in Settings → Jellyfin links.

**Box office is empty.**
Choose the regions in Settings, then run `boxoffice-refresh` once.

**Stats show "estimated".**
Install Jellyfin's Playback Reporting plugin for exact watch time.

**Push notifications stopped.**
Webhooks → Push notifications shows if the daily quota is reached (push resumes at UTC midnight). Check that the phone
allows notifications for the app and that the category is on in the app. Nothing is sent while dry-run is on.

**Notifications do not show the title or the poster.**
The phone gets them from your server, so it must be able to reach it when the notification arrives (a server reachable
only at home gives generic notifications elsewhere). The app and the relay must also be recent enough, see
[push notifications](push-notifications.md#what-a-notification-shows).

**Permission errors on `/config` at start.**
Set `PUID`/`PGID` to the owner you want; the container fixes the ownership of `/config` itself when it starts as root.
If you run it with `user:`, the folder must already belong to that user.

**Where are the logs?** `docker logs tipsarr`. `TIPSARR_LOG_LEVEL=debug` for more.

**Which Jellyfin versions?** <!-- TODO: state the minimum Jellyfin version tested. -->

Still stuck? Search the [issues](https://github.com/Rombond/tipsarr/issues) or open one with the bug report form.
