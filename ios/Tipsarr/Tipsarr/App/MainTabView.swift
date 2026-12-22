import SwiftUI
import UIKit
import UserNotifications

enum AppTab: Hashable {
    case teasers, discover, search, requests, library, profile

    /// The tabs to show, in the system bar's order (Search last, as the iPhone has it). Profile is not a tab: it opens
    /// from the top right of Discover. Teasers only while the server can serve it.
    static func tabs(teasers: Bool) -> [AppTab] { (teasers ? [.teasers] : []) + [.discover, .requests, .library, .search] }
}

/// The app's navigation: one system `TabView` in every context (iPhone, iPad, iPhone Duo). The system places the
/// bar (bottom, top, or on the side on the Duo); a tab never adds a second split view next to it.
struct MainTabView: View {
    @Environment(SessionManager.self) private var session
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let account: Account
    let profile: Profile
    @State private var router = AppRouter()
    /// The right column of the unfolded Duo in landscape (Discover and Library): the picked title.
    @State private var pane = DetailPane()
    /// True while the Duo is unfolded in landscape: the two-column shell of Discover and Library.
    @State private var duoLandscape = false
    /// The title on screen in the current tab's stack (Discover, Library), for the fold and unfold hand-over.
    @State private var shownMedia: MediaRoute?
    /// The bar column on the right of a sideways screen (the Duo, folded or not): detail banners run under it.
    @State private var trailingInset: CGFloat = 0
    @State private var toast = ToastCenter()
    /// Bumped when the window's appearance changes: the sidebar footer is not rebuilt by the system otherwise,
    /// and its row kept the colours of the appearance the app was launched in.
    @State private var appearanceTick = 0
    /// Width of the side bar when the bar sits on the side (iPad, the Duo): the feed keeps its buttons and text
    /// clear of it. Measured on the footer itself, the only place the system puts content inside the bar.
    @State private var sidebarWidth: CGFloat = 0
    /// Whether the side bar shows, from UIKit before it moves: the measured width only settles once the bar has
    /// finished folding into a top bar (about 2 s), so the feed follows this instead, in step with the bar.
    @State private var sidebarShown = true
    @State private var pendingCount = 0
    @State private var ratings: RatingProvider
    /// The Teasers feed and its first trailers are prepared here, so opening the tab shows a picture at once.
    @State private var teasersModel: TeasersModel
    @State private var teaserVideos: TeaserVideoPool
    @State private var live = LiveUpdates()
    /// The Teasers tab only exists while the server reports `features.teasers`.
    private var teasersOn: Bool { session.serverStatus?.teasersAvailable ?? false }
    private var tabList: [AppTab] { AppTab.tabs(teasers: teasersOn) }

    init(account: Account, profile: Profile) {
        self.account = account
        self.profile = profile
        _ratings = State(initialValue: RatingProvider(
            api: TipsarrAPI(serverURL: account.serverURL, token: account.token),
            source: RatingSource(rawValue: profile.ratingSource) ?? .tmdb
        ))
        _teasersModel = State(initialValue: TeasersModel(api: TipsarrAPI(serverURL: account.serverURL, token: account.token)))
        _teaserVideos = State(initialValue: TeaserVideoPool(token: account.token))
    }

    var body: some View {
        tabs
        // Attached before the environment values below: a sheet only inherits what is injected inside it.
        .sheet(isPresented: $router.profileOpen) {
            ProfileView(account: account, profile: profile, api: api, path: $router.profilePath) {
                router.profileOpen = false
                router.tab = .requests
            }
            // Page size on iPad: the form size cut the most-watched posters and their captions, and a form sheet does not grow.
            .tipsarrSheet(detents: [.large], sizing: .page)
        }
        .sheet(isPresented: $router.settingsOpen) {
            SettingsScreen(account: account, profile: profile, path: $router.settingsPath) { router.settingsOpen = false }
                .tipsarrSheet(detents: [.large], sizing: .page)
        }
        .environment(\.imageSource, ImageSource(serverURL: account.serverURL, token: account.token))
        .environment(\.appContext, AppContext(api: api, profile: profile))
        .environment(\.ratingProvider, ratings)
        .environment(\.liveUpdates, live)
        .environment(toast)
        .modifier(ToastOverlay(center: toast))
        // Hardware keyboard: Cmd+1...5 switch tabs, Cmd+F opens Search.
        .background {
            ForEach(Array(tabList.enumerated()), id: \.element) { index, tab in
                Button("") { router.tab = tab }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .accessibilityHidden(true)
            }
            Button("") { router.tab = .search }
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityHidden(true)
        }
        // A server without trailer files has no Teasers tab: if it was selected, Discover takes over.
        .onChange(of: teasersOn, initial: true) { _, on in
            if !on && router.tab == .teasers { router.tab = .discover }
        }
        .task { await session.refreshStatus() }
        .task(id: teasersOn) {
            // The first two trailers start buffering now (paused), long before the tab is opened.
            guard teasersOn else { return }
            await teasersModel.loadIfNeeded()
            for teaser in teasersModel.items.prefix(2) { _ = teaserVideos.video(for: teaser) }
        }
        .onChange(of: profile.ratingSource) { _, new in ratings.setSource(RatingSource(rawValue: new) ?? .tmdb) }
        .onChange(of: session.signingOut) { _, leaving in
            guard leaving else { return }
            router.settingsOpen = false
            router.profileOpen = false
        }
        .task(id: router.tab) { await refreshPending() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshPending(); await session.refreshStatus() } }
        }
        // Server stream: only while the app is in the foreground.
        .task(id: scenePhase) {
            if scenePhase == .active { live.start(server: account.serverURL, token: account.token) } else { live.stop() }
        }
        .onChange(of: live.requestsTick) { Task { await refreshPending() } }
        .onChange(of: session.pendingLink) { Task { await consumeLink() } }
        .task { await consumeLink() }
        .onDisappear { live.stop() }
        .onChange(of: pendingCount) { _, count in
            // Same number on the app icon as on the Requests tab (admins only).
            Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
        }
        .task {
            // The server knows the language the app shows (titles and descriptions follow it) and the region (release
            // dates, box office): no region yet, or the one the app took from the iPhone earlier, becomes the iPhone's
            // current one; a region the person picked is kept (see `AutoRegion`). One call, so the tabs below are
            // rebuilt once and no second update is cancelled by that rebuild.
            let code = Bundle.main.preferredLocalizations.first ?? "en"
            let language = !profile.language.lowercased().hasPrefix(code) && !(profile.language.isEmpty && code == "en") ? code : nil
            let region = AutoRegion.pending(profileRegion: profile.region, deviceRegion: Locale.current.region?.identifier, accountID: account.id)
            guard language != nil || region != nil, let updated = try? await api.updatePreferences(language: language, region: region) else { return }
            if let region { AutoRegion.record(region, for: account.id) }
            session.update(profile: updated)
        }
        .task {
            // People who manage requests see their pending count on the icon, so they are asked at once (alerts, sounds and the badge together).
            // Never while signing out: the system prompt would then show over Connect.
            if profile.can(.manageRequests), !session.signingOut, case .ready = session.phase, !Task.isCancelled {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            }
            guard !Task.isCancelled, !session.signingOut else { return }
            await PushManager.shared.attach(account: account, pushAvailable: session.serverStatus?.pushAvailable ?? false)
            ToastBridge.center = toast
            await LiveFollowManager.shared.attach(account: account, liveFollowAvailable: session.serverStatus?.liveFollowAvailable ?? false)
        }
        // A new language, region or account rebuilds the tabs, so every list is fetched again with them. The profile
        // language counts too: it is updated above after the iPhone's language changed, and Discover was loaded
        // with the old one in the meantime.
        .id("\(account.id)|\(settings.language ?? "")|\(profile.language)|\(profile.region)")
    }

    /// The system tab bar, in every window size. The system decides where it goes (bottom on iPhone, top on iPad,
    /// on the side on the Duo); the app never draws its own.
    private var tabs: some View {
        TabView(selection: $router.tab) {
            if teasersOn {
                Tab("m.tab.teasers", systemImage: "play.rectangle", value: AppTab.teasers) { content(.teasers) }
            }
            Tab("m.tab.discover", systemImage: "safari", value: AppTab.discover) { content(.discover) }
            Tab("m.tab.requests", systemImage: "checklist", value: AppTab.requests) { content(.requests) }
                .badge(profile.can(.manageRequests) ? pendingCount : 0)
            Tab("m.tab.library", systemImage: "books.vertical", value: AppTab.library) { content(.library) }
            // iPhone: a normal last tab, so the search field stays visible under the title. Wide windows: the system's search tab
            // (magnifying glass in the bar, a text row in the sidebar).
            Tab("m.tab.search", systemImage: "magnifyingglass", value: AppTab.search, role: sizeClass == .regular ? .search : nil) { content(.search) }
        }
        // The Duo's posture: unfolded in landscape, Discover and Library split into a list and a pane.
        .onGeometryChange(for: Bool.self, of: { FoldInfo.landscapeUnfolded($0) }) { duoLandscape = $0 }
        .environment(\.duoUnfolded, duoLandscape)
        .environment(\.mediaShown) { shownMedia = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.trailing }) { trailingInset = $0 }
        .environment(\.paneTrailingInset, trailingInset)
        // The open title follows the fold: folding pushes the pane's title as a page, unfolding moves a pushed title
        // into the pane. Otherwise the folded screen shows the list, and unfolding shows the same title twice.
        .onChange(of: duoLandscape) { _, unfolded in handOver(unfolded: unfolded) }
        // A title picked on one tab does not carry over to the next.
        .onChange(of: router.tab) { _, _ in pane.content = nil; pane.expanded = false }
        // A bottom bar on iPhone; on iPad (and the Duo's inner display) the tabs live in the system sidebar, which the person can
        // fold into a top bar. That sidebar is the tab view's, not a split view of ours: tabs may still hold their own two columns.
        .tabViewStyle(.sidebarAdaptable)
        .defaultAdaptableTabBarPlacement(.sidebar)
        // A phone held sideways in Teasers: the bar shrinks to a small button while the feed scrolls, so it does not sit
        // over the teaser's text; it comes back with a tap. It stays (never hidden) so the tab can still be left.
        .tabBarMinimizeBehavior(router.tab == .teasers && verticalSizeClass == .compact ? .onScrollDown : .automatic)
        .tabViewSidebarHeader {
            HStack(spacing: Tokens.Spacing.md) {
                Image("IconPreviewDefault")
                    .resizable()
                    .frame(width: 36, height: 36)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(verbatim: "Tipsarr").font(.title2.weight(.bold))
            }
        }
        .tabViewSidebarBottomBar {
            Button { router.openProfile() } label: {
                HStack(spacing: Tokens.Spacing.md) {
                    AvatarView(userID: profile.id, name: profile.name, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        // Token colours, not the bar's defaults: the footer kept the appearance it was built in
                        // when the system appearance changed under it, and these resolve per trait.
                        Text(verbatim: profile.name).font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.palette.fg)
                        Text(verbatim: account.serverURL.host() ?? account.serverURL.absoluteString)
                            .font(.caption).foregroundStyle(Tokens.palette.mutedFg).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            // Clear of the rounded corners of the screen: the row sat on the bezel.
            .padding(.horizontal, Tokens.Spacing.lg)
            .padding(.bottom, Tokens.Spacing.lg)
            .id(appearanceTick)
            .background {
                // Where the bar ends on screen, not the footer's own width: folded into a top bar, the footer slides off
                // the leading edge (or goes), and the feed must take the whole width back.
                GeometryReader { probe in
                    let frame = probe.frame(in: .global)
                    // Only a bar on the leading edge pushes the feed (a bar on the other side, or off screen, does not).
                    let edge = frame.minX < 40 ? max(0, frame.maxX) : 0
                    Color.clear
                        // The last width the bar had: kept while it is folded, for when it comes back.
                        .onAppear { if edge > 0 { sidebarWidth = edge } }
                        .onChange(of: edge) { _, now in if now > 0 { sidebarWidth = now } }
                }
            }
        }
        .environment(\.sidebarWidth, sidebarShown ? sidebarWidth : 0)
        .background { AppearanceWatch { _ in appearanceTick += 1 } }
    }

    @ViewBuilder private func content(_ tab: AppTab) -> some View {
        switch tab {
        // Discover, Library, Search and Teasers are plain navigation stacks: a title opens by pushing its screen.
        case .teasers:
            TeasersView(model: teasersModel, pool: teaserVideos, isSelected: router.tab == .teasers, path: $router.teasersPath) {
                // The server stopped serving Teasers while the tab was open.
                Task { await session.refreshStatus() }
                router.tab = .discover
            }
            .background(SidebarVisibilityProbe { shown in sidebarShown = shown }.frame(width: 0, height: 0))
        case .discover: listPane(DiscoverView(api: api, path: $router.discoverPath, openProfile: { router.openProfile() }, openSettings: { router.openSettings() }))
        case .search: SearchView(api: api)
        case .requests: RequestsView(api: api, canManage: profile.can(.manageRequests), canViewAll: profile.can(.requestView), path: $router.requestsPath, selection: $router.requestsSelection) { router.tab = .discover }
        case .library: listPane(LibraryView(api: api, path: $router.libraryPath))
        case .profile: EmptyView() // not a tab: Profile is the sheet above
        }
    }

    /// Moves the open title between the pane (unfolded) and the tab's stack (folded), Discover and Library only.
    private func handOver(unfolded: Bool) {
        guard router.tab == .discover || router.tab == .library else { return }
        let path = router.tab == .discover ? \AppRouter.discoverPath : \AppRouter.libraryPath
        if unfolded {
            // Only a title pushed straight from the list: deeper pages stay a stack.
            guard router[keyPath: path].count == 1, let route = shownMedia else { return }
            router[keyPath: path].removeLast()
            pane.open(route, from: nil)
            // Once the list has its half width, scroll the title's poster into view, as after a pick.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pane.revealHandedOver() }
        } else if case .media(let route) = pane.content {
            pane.content = nil
            pane.expanded = false
            router[keyPath: path].append(route)
        }
    }

    /// Discover and Library on the unfolded Duo in landscape get the two-column shell; elsewhere they stay whole.
    @ViewBuilder private func listPane<V: View>(_ view: V) -> some View {
        // Always the same shell, the pane only on the Duo: switching between two view trees on a fold rebuilt the
        // list (its scroll position lost, its loads cancelled into an error).
        HybridSplitView { view }
            .environment(\.detailPane, duoLandscape ? pane : nil)
    }

    private var api: TipsarrAPI { TipsarrAPI(serverURL: account.serverURL, token: account.token) }

    /// A link for this account's server opens its screen; links for another server wait for that account.
    private func consumeLink() async {
        guard let link = session.pendingLink, link.host == account.serverURL.host()?.lowercased() else { return }
        session.clearPendingLink()
        await router.open(link.target, api: api)
    }

    private func refreshPending() async {
        // Not an admin (anymore): the icon must not keep the count a previous account left there.
        guard profile.can(.manageRequests) else {
            pendingCount = 0
            try? await UNUserNotificationCenter.current().setBadgeCount(0)
            return
        }
        // "New request" alerts of requests handled elsewhere go away with the count.
        Task { await RequestAlerts.cleanUp(account: account, onlyAccount: session.accounts.accounts.count == 1) }
        guard let counts = try? await api.requestCounts() else { return }
        pendingCount = counts.pending
        // Set here too: onChange does not fire when a rebuilt view fetches the number the icon lacks.
        try? await UNUserNotificationCenter.current().setBadgeCount(counts.pending)
    }
}

/// Zero-size view that reports the window's appearance. The tab view's sidebar footer is not rebuilt by the
/// system when the appearance changes under it (its row kept the colours of the launch appearance), so the
/// main screen rebuilds the footer itself when this fires.
private struct AppearanceWatch: UIViewRepresentable {
    var onChange: (ColorScheme) -> Void

    func makeUIView(context: Context) -> WatchView {
        let view = WatchView()
        view.onChange = onChange
        return view
    }
    func updateUIView(_ view: WatchView, context: Context) { view.onChange = onChange }
}

private final class WatchView: UIView {
    var onChange: ((ColorScheme) -> Void)?
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        onChange?(traitCollection.userInterfaceStyle == .dark ? .dark : .light)
    }
}

/// Tells when the tab view's side bar shows or hides, as soon as it starts to move. SwiftUI has no such signal,
/// the bar's footer only reports its place once the bar has settled, and the bar's delegate belongs to the tab
/// view. So this watches `UITabBarController.sidebar.isHidden` on each frame (a plain read) and reports changes.
private struct SidebarVisibilityProbe: UIViewRepresentable {
    var onChange: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.onChange = onChange
        return probe
    }
    func updateUIView(_ probe: Probe, context: Context) { probe.onChange = onChange }

    final class Probe: UIView {
        var onChange: ((Bool) -> Void)?
        private var link: CADisplayLink?
        private var shown: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func tick() {
            guard let tabs = tabBarController else { return }
            let now = !tabs.sidebar.isHidden
            guard now != shown else { return }
            let first = shown == nil
            shown = now
            if first { onChange?(now) } else { withAnimation(.easeInOut(duration: 0.3)) { onChange?(now) } }
        }

        /// The tab bar controller holding this view: up the responder chain, or anywhere in the window.
        private var tabBarController: UITabBarController? {
            var responder: UIResponder? = self
            while let current = responder {
                if let tabs = current as? UITabBarController { return tabs }
                responder = current.next
            }
            return Self.find(in: window?.rootViewController)
        }

        private static func find(in controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children { if let tabs = find(in: child) { return tabs } }
            return find(in: controller.presentedViewController)
        }
    }
}
