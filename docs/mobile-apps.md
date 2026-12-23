# Mobile apps

Native apps for iOS/iPadOS (SwiftUI) and Android (Kotlin, Jetpack Compose), with the same features as the web interface:
discovery, search, requests (including 4K), request progress, issues, watchlist, profiles and stats, admin approval,
and the Teasers tab when enabled on the server.

- **iOS and iPadOS**: [App Store](https://apps.apple.com/app/id6821344803).
- **Android**: signed APK attached to each [GitHub release](https://github.com/Rombond/tipsarr/releases/latest)
  (`tipsarr-<version>.apk`). Add this repository to [Obtainium](https://github.com/ImranR98/Obtainium) to get updates.
  Not on Google Play for now (internal testing only).

## Connecting

Enter your server's address (for example `https://tipsarr.example.org`) and sign in with your Jellyfin username and
password. Several servers or accounts can be added. The server must be reachable from the phone: on the home network,
over a VPN, or through a reverse proxy with HTTPS.

To try the apps without a server, use the [demo](demo.md) address `https://tipsarr-demo.brebond.com` and sign in
as `admin` / `demo` (admin rights) or `user` / `demo` (plain user). Signing in starts your own sandbox; when it ends
(30 minutes idle, 60 minutes at most) the app returns to its sign-in screen. Push notifications are off in the demo.

## Language and region

The apps show titles and descriptions in the phone's language. The iOS app also takes the phone's region (release
dates, box office) until you pick one in Settings > Region: after you change the phone's language and region, the
next launch uses the new ones. A region you picked (in the app, on the web or on Android) is kept.

## App icon

Settings > App icon changes the icon on the home screen: the classic light, dark and monochrome ones, and 72 themed ones
(holidays, seasons, styles, cinema).

**Automatic**, on by default, keeps the usual icon all year and shows a themed one on the big days of the phone's
region: New Year's Day, Valentine's Day, Easter, the first day of each season, Bastille Day in France, Halloween... It
lasts that day only, except in December, which is themed from the 1st to the 31st. **Icon of each day** lists those days
and lets you give each one another icon (the vampire on 31 October, say), or the usual one to skip it, while Automatic
stays on. Turn it off to keep the current icon, or pick any icon: it
then stays until you change it. An icon picked in an earlier version of the app is kept.

iOS only lets an app change its icon while it is open, and shows a message each time: a themed icon appears if you open
the app that day, and goes away the next time you open it. The first change waits for the second launch. Android changes
it by itself within a few hours, or when you leave the app; some launchers remove the app's shortcut from the home
screen when that happens.

## Notifications

See [push notifications](push-notifications.md). The admin turns push on for the server; each person then allows
notifications on their phone and chooses the categories in the app's settings. They show the poster, the title and who did it, fetched from your
server.

## Wide screens

On the iPhone Duo unfolded and held sideways, and on an unfolded Android foldable held sideways, Discover and Library
show the title you pick beside the list: the list keeps the left half and the detail opens in the right half,
replacing it when you pick another. Two buttons on the detail's bar drive it: one expands the detail to the full
screen (the same button brings it back to the split), and one closes it and returns the list to full width. On
Android, Back collapses an expanded title before going back anywhere else. On every other screen — phone, folded
phone, tablet — the list takes the whole screen and a title opens as its own page.

On Android, wide windows — a tablet, an unfolded phone — get more room to work with: the tabs move to a rail at the
side, which a menu button expands or collapses (it starts collapsed; on all but the largest windows it stays
collapsed, and its button hides, while a list is split beside a page); held sideways, the Requests tab shows the request
list beside its detail and Settings shows its list beside the open page; and Search shows recent searches and genres
in two columns.

## Compatibility

The apps are built from the same API spec as the server (`api/openapi.yaml`) and tolerate fields added by newer
servers. Keep the server up to date; an app newer than the server may hide features the server does not have.

## Building them yourself

See [`ios/README.md`](../ios/README.md) and [`android/README.md`](../android/README.md). Android needs a
`google-services.json` from your own Firebase project; push to a self-built app needs your own relay (see above).
