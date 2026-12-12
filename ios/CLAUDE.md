# iOS app

SwiftUI, project `Tipsarr/Tipsarr.xcodeproj`, sources in `Tipsarr/Tipsarr/` (`App/`, `Core/`, `DesignSystem/`, `Features/`). Building needs a Mac with Xcode: on Linux, edit only and say it is unbuilt.

- API client: swift-openapi-generator build plugin reads `Tipsarr/Core/API/openapi.yaml` (+ `openapi-generator-config.yaml`). That yaml is a copy made by `make generate` from `api/openapi.yaml` with `additionalProperties: false` stripped, so an older app decodes a newer server. Never edit it by hand; hand-written wrappers are `TipsarrAPI+*.swift` and `*Models.swift`.
- `DesignSystem/Tokens.swift` is copied by `make generate`. `Localizable.xcstrings` and `InfoPlist.xcstrings` come from `make ios-strings` (from `locales/`), never edited in place.
- The project file `project.xcproj` is in JSON format. Version: `MARKETING_VERSION` (user version) and `CURRENT_PROJECT_VERSION` (build number, bump for every upload) there.
- Push: `Tipsarr.entitlements` holds `aps-environment`; registration goes through `TipsarrAPI+Push.swift` to the server, which talks to the push relay.
- Layouts: iPhone tabs (`App/MainTabView.swift`), iPad and foldable layouts (`Core/Layout/AdaptiveLayout.swift`, `FoldInfo.swift`). Check both when changing a screen.

## Wide screens (iPad, iPhone Duo)

Native SwiftUI only for core navigation (tabs, split views, search, toolbars): never draw a custom tab bar, sidebar or navigation chrome, it breaks the HIG ([iPadOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ipados), [iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)). The Duo is not special-cased: it gets the same layout as an iPad from its window size.

- One system `TabView` (`App/MainTabView.swift`, `.sidebarAdaptable`, default placement sidebar) in every context: iPhone, iPad, Duo, any window size. The system places the bar (bottom on iPhone, sidebar on iPad that folds into a top bar, on the side on the Duo). Search has `role: .search` on wide windows only (on iPhone it stays a normal tab, its field under the title). Never hide the bar to make a tab full screen except while the user pinches a Teaser (the eye button brings it back); never in landscape.
- The tab view's sidebar is not a split view: a tab may add one `NavigationSplitView` (two columns) next to it, never more. Only Requests (list and detail) and the Settings sheet use one. Discover, Library, Search and Teasers are plain `NavigationStack`s that push titles with `navigationDestination` (`mediaDestinations()`).
- Each column of a split view has its own background level (`ColumnTier`, `columnBackground(_:)`): list column secondary, detail primary. `columnBackground` sets the container background too, so no black bar shows under the system bars.
- Keep the system sidebar toggle where a split view offers it (Requests): bind `columnVisibility` to `@State`, never `.constant(.all)`. Settings removes it on purpose (the close button lives in its left column).
- `navigationDestination` goes inside the `NavigationStack` of a column (on its root content), never on the stack itself: a link in a detail column would look for a column after it.
- Sheets inside sheets do not always inherit `@Observable` environment objects on a Mac (iPad app): pass `.environment(toast)` explicitly, and copy environment values into locals before an `await`.
- Safe areas: content that is tapped (Teasers buttons, the account row at the bottom of the sidebar) stays inside them, on all four sides, with padding from the screen's corners. Only backgrounds and video run under them. On a phone held sideways (`verticalSizeClass == .compact`) the Teasers buttons are a row, not a column.
- The detail banner stretches with a render effect (`visualEffect` + `scaleEffect` from its bottom edge), never by resizing its frame with the pull: that clips the image while dragging or refreshing. Do not put `backgroundExtensionEffect()` on a view that stretches.
- Do not read the device or `UIScreen`; use sizes (`onGeometryChange`, size classes). `FoldInfo` only reads the laptop posture of the Duo for Teasers.

## Apple developer documentation

developer.apple.com pages are rendered with JavaScript, so fetch them as Markdown instead. For `/documentation` pages, add `.md` to the URL (https://developer.apple.com/documentation/swiftui/view.md). For `/design` and `/tutorials` pages, also insert `/tutorials/data` before the path (https://developer.apple.com/tutorials/data/design/human-interface-guidelines/buttons.md). A few tutorial pages, such as overviews, have no Markdown version; for those, use `.json` in place of `.md` (https://developer.apple.com/tutorials/data/tutorials/swiftui.json).

SF Symbols can be utilized by AI agents (Claude Code, ChatGPT Codex, Cursor) through the executable: '/Applications/SF Symbols.app/Contents/Executables/sfsymbols'