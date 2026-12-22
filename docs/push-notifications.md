# Push notifications

The iOS and Android apps can show notifications when a request is approved, declined, fails or becomes available, when
someone requests a title (for people who approve requests) and when an issue is reported, commented or resolved.

## What a notification shows

The poster, the title (with the seasons, or the episode for an issue) and who did it: "Alice requested Dune", "Dune. Reason:
already on another service", "Bob commented on the issue with Severance (S1 · E3)". This works for every user, with any relay
key.

**These details come from your own server, not from the relay.** The notification that reaches the phone only holds an
event, an id and your server's host name; before showing it, the app asks your server for the rest with the account
signed in on the phone (so nobody sees more than they could in the app). With several accounts, the one of the server
that sent the notification is used.

When the phone cannot reach your server within about 5 seconds (a server reachable only at home, no network, signed
out), the notification still arrives, with a generic text such as "Your request is ready to watch.".

It needs a recent app, this version of Tipsarr or later, and a push-relay that supports `enrich`. With an older app or
relay, notifications keep their generic text; when the relay is too old, Tipsarr logs a warning and tries again after an hour.

## Why a relay

Apple (APNs) and Google (FCM) deliver a notification to an app only when it is signed with the credentials of that
app's publisher. A self-hosted Tipsarr server does not have them, and they cannot be handed out. So the publisher runs a
small relay, [push-relay](https://github.com/Rombond/push-relay) (MIT), at `https://push.brebond.com`:

```
Tipsarr server ──HTTPS, server key──► push-relay ──► APNs (iOS) / FCM (Android) ──► phone
       ▲                                                                              │
       └────────── the app fetches the details from your server, then shows it ◄──────┘
```

## Turning it on

Webhooks → Push notifications → **Turn on mobile notifications** (no address to type: the official relay is used). The server registers once with the relay and gets a
key of its own (it identifies itself with a random install id it generates and keeps). Then each person allows
notifications in the app and chooses which kinds they want (their requests, requests to approve, issues).

Nothing is sent while `TIPSARR_DRY_RUN` is on: the log only says which push would have gone out.

You can also paste a key given by a relay operator instead of registering, under **Advanced** in the same section.

## What goes through the relay

For each notification Tipsarr sends: the device's push token, the platform, the event name (e.g. `request.approved`),
an id (request or issue number), the language (`en`, `fr`) and the host name the app uses for your server (so a phone
with several accounts opens the right one), and whether the app completes the notification itself. At registration it sends the install id, your server's public Tipsarr
address if you set one for links, and the Tipsarr version.

The relay builds a generic text from its own templates, for example "Your request was approved", which the app replaces. **No title, user name,
comment or poster** goes through the relay, Apple or Google. A key from the public relay can never send free text.

The relay does not store device tokens and logs only a short hash of them. It keeps the server keys (hashed), usage
counters, the install id, the optional server address and version, and a keyed hash of the registering IP address
(dropped after 30 days by default). See [PRIVACY.md](../PRIVACY.md).

## Alerts of requests already handled

Once a request no longer waits for a decision (approved, declined, deleted, or closed because the library has the
title), its "New request" alert goes away on every phone that got it, the phone of the person who decided included:

- **At once**, with a silent notification: the same event name, id and server host name as the alert, no text, nothing
  shown. This needs a push-relay that takes background pushes, with `background: true` for the app. Without it Tipsarr
  logs one line, tries again after an hour at the earliest, and alerts work as before. iOS may delay or drop silent
  notifications and never delivers them to an app that was force-quit; Android may delay them on an idle phone, and a
  phone that was offline gets only the last one.
- **When the app is opened** by someone who approves requests: it asks your server about the "New request" alerts still
  shown and removes those already handled. This works with any relay.

A request approved automatically as it is made sends no "New request" alert, unless it still waits for a decision (for
example because no Radarr or Sonarr is configured).

Other alerts stay. A silent notification counts against the daily quota like an alert, and goes to the devices that
have "requests to approve" on.

## Quota

A key from the public relay has a **daily quota** of notifications (shown in Webhooks → Push notifications). When it is reached, Tipsarr
pauses push until the next UTC midnight and Webhooks → Push notifications shows until when; webhooks keep working. A key unused for 90 days
is deleted by the relay; Tipsarr registers again on its own when the relay refuses its key.
<!-- TODO: confirm the public relay's actual quota and unused-key settings (relay defaults: 200 per day, 90 days, 30 days). -->

## Following a request

In the iOS and Android apps, swipe a request and tap **Follow** (or use the button on the request). Its progress then
shows outside the app, updated on its own: a Live Activity on the iOS lock screen and Dynamic Island, an ongoing
notification on Android (a Live Update on Android 16 and later). It moves from requested to approved, downloading with
its percentage, then available, and ends by itself. Swipe again (**Unfollow**) to stop. The apps have a setting to turn
the feature off.

What goes through the relay for a followed request: the Live Activity token (iOS) or the device's push token (Android),
the request id, the host name of your server, and the state: stage (`requested`, `approved`, `searching`,
`downloading`, `available`, `declined`, `failed`), percent, time left and a timestamp. **No title or poster**: the app
keeps them on the phone.

Stage changes are sent at once. Download progress is sent at most once a minute, when it moved, or every
5 minutes. A follow ends when the request is available, declined, failed or deleted, after 8 hours on iOS (Apple's
limit for a Live Activity) and 24 hours on Android.

Live updates count against their own daily quota at the relay (2000 per day on a key from the public relay), so a long
download never uses up the quota of regular notifications. Following needs push-relay 1.1.0 or later: with an older
relay, Tipsarr logs a warning and sends no live updates.

## Requests for several seasons

A request for several seasons of a show sends one "Now available" notification, when every requested season is available.

When one of the requested seasons is still airing (or announced without any episode yet), waiting for it could take weeks.
Tipsarr then announces the others early: one notification for all of them, about 3 minutes after the last one is
complete, and another when the airing season is complete too. Seasons that are not airing but still downloading are
waited for, so they are never announced one by one.

## Running your own relay

You can run push-relay yourself (see its README), but **the apps from the App Store and Google Play only work with the
official relay**: a notification for those apps must be signed with the publisher's Apple key and Firebase project.
Your own relay is useful only with your own build of the apps (your bundle id, Apple push key and Firebase project), or
for other apps. In Tipsarr, set the relay address and key under Webhooks → Push notifications → Advanced.

With your own relay and a manually issued key, you can turn on "Name the title in alerts" if the relay allows free text
for the app: the title then goes through the relay and Apple/Google. It is only useful for phones that cannot reach your
server, since the apps get the details from it otherwise.

## Alternatives

Do not want any third party involved? Leave push off and use [webhooks](notifications.md) to a self-hosted ntfy or
Gotify, or to Pushover, Telegram, Discord and others.
