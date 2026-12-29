# Media players that support Seerr

Some Jellyfin players let you browse and request titles through Seerr (Jellyseerr, Overseerr). Tipsarr answers the same
API under **`/seerr`**, so these players can use Tipsarr instead. Give them this address where they ask for Seerr's:

```
http://tipsarr:8080/seerr
```

Requests made this way are ordinary Tipsarr requests: same rights, limits, approval and dry-run. Nothing is requested
without someone asking for it.

## Moonfin

The Moonfin apps (Apple TV included) reach Seerr through **Moonbase**, Moonfin's plugin for the Jellyfin server, so the
plugin is required and the address is set once, in Jellyfin:

1. In Jellyfin, add the plugin repository `https://raw.githubusercontent.com/Moonfin-Client/Plugin/refs/heads/master/manifest.json`,
   install Moonbase from the catalog and restart Jellyfin. In the plugin's settings, turn Seerr on, enter Tipsarr's
   address **ending in `/seerr`**, and test it. It must be reachable from the Jellyfin server, and must not go through a
   proxy login page (Authelia...).
2. In the app, sign in to Seerr with your **Jellyfin** user name and password, or with Quick Connect if it is on in
   Jellyfin. Choose the Jellyfin sign-in; there are no separate Seerr accounts.

People who only use single sign-on in Tipsarr sign in here with their Jellyfin password or Quick Connect.

## What works

Search, discover rows, movie, show, person and collection pages, availability, requests (seasons, quality profile, root
folder), approving and declining, download progress, limits, watchlist, recently added, and issues.

## What does not

- **Separate 4K requests.** Tipsarr has one Radarr and one Sonarr; pick a 4K quality profile in the advanced options.
- **Moonfin's Radarr/Sonarr calendar and stuck downloads.** Its plugin reads the Radarr and Sonarr API keys from Seerr;
  Tipsarr never hands them out.
- **Moonfin's request notifications.** Its plugin sets up a webhook in Seerr's settings, which Tipsarr does not have. Use
  Tipsarr's [notifications](notifications.md).
- **Custom discover sliders** and Seerr's administration: use Tipsarr itself.

Other players that sign in to Seerr with a Jellyfin account should work too, but only Moonfin's calls were checked.

## Turning it off

Set `TIPSARR_SEERR_API=false`. The public demo never has it.
