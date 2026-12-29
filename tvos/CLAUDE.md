# Apple TV app

SwiftUI, tvOS 26+, dark only. A Jellyfin client (library, playback) that also discovers and requests titles through Tipsarr.

- The Xcode project is generated: edit `project.yml`, then `xcodegen generate` in `tvos/`, and commit both. Never edit `TipsarrTV.xcodeproj` by hand.
- Shared with iOS, compiled in place (see `project.yml`): `ios/Tipsarr/Tipsarr/Core/API`, image loader, `LText`, `Plural`, `Tokens`, `RequestState`. A change there must build in both apps.
- Strings: `locales/<lang>/tvos.json` (keys `tv.*`) on top of the web and mobile ones; `make generate` writes `design/generated/tvos/Localizable.xcstrings`, used in place.
- Two sessions, one sign-in (`App/TVSession.swift`): the user name and password, or one Quick Connect code (`App/QuickConnect.swift`), open a Tipsarr session and a Jellyfin session. Jellyfin's address comes from the `watchUrl` of a library title. If Tipsarr is https and that address is http, the app asks before sending the password there.
- Several profiles (`App/AccountStore.swift`): tokens stay in the Keychain shared by all users of the Apple TV; the app runs as the current Apple TV user, so preferences and iCloud are per user.
- iCloud key-value storage (`App/SyncedStore.swift`) holds the profile list and settings, never a token: tvOS does not sync the Keychain. A new per-profile setting goes through `SyncedStore`.
- Home rows: `Features/Home/HomeLayout.swift`. Skip buttons: `Player/Segments.swift` (`TV_SEGMENTS=1` fakes them in Debug).
- Top Shelf (`TopShelf/`, an extension): asks Jellyfin itself, with the active profile's session that `TopShelfAccess` keeps in the app group's Keychain. Its links (`tipsarr-tv://`) go through `TVSession.open`.
- The app signs in to Tipsarr as platform `ios`: released servers refuse any other value than `ios` and `android`.
- Playback: AetherEngine (LGPL-3.0 with an App Store exception, pinned in `project.yml`), only used in `Player/`. Do not copy code from Moonfin, KSPlayer or Sodalite (GPL) or Swiftfin (MPL).
- Play is only offered for a title that is in the library.
- Jellyfin shows the Apple TV under its own name, read from its network name (`TVSession.deviceName`). Home assistants should target the Jellyfin device id: it does not change when the TV is renamed.
- Trailers: Jellyfin's local trailer, else the YouTube app. No stream extraction from YouTube.
- Tiles go through `Rail` (`DesignSystem/Theme.swift`) or `TileGrid`, never `LazyVGrid`: up and down keep the column (`DesignSystem/FocusColumn.swift`).
- A pushed screen always holds something focusable, its spinner included: without focus, Menu leaves the app instead of going back.
- Icon and Top Shelf images: `swift design/icon/build-tvos.swift`.

## Run it from the terminal

`App/DebugLaunch.swift` (Debug builds) reads environment variables to sign in and open a screen without typing:

    SIMCTL_CHILD_TV_SERVER=http://localhost:8088 SIMCTL_CHILD_TV_USER=alice SIMCTL_CHILD_TV_PASSWORD=test SIMCTL_CHILD_TV_OPEN=movie:1 \
      xcrun simctl launch --terminate-running-process booted com.brebond.tipsarr-app

The fake Jellyfin of `dev/run.sh` has no video: playback needs a real Jellyfin. The simulator shows neither HDR nor Dolby Vision: check those on an Apple TV.
