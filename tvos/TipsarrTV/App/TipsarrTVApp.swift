import SwiftUI
import TVServices

@main
struct TipsarrTVApp: App {
    @State private var session = TVSession()
    @State private var playback = PlaybackCenter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(playback)
                .preferredColorScheme(.dark)
                .task { await session.followCloud() }
                .onOpenURL { session.open($0) }
                // Back on the home screen: progress has changed.
                .onChange(of: scenePhase) { _, now in
                    if now == .background { TVTopShelfContentProvider.topShelfContentDidChange() }
                }
                #if DEBUG
                .task { await DebugLaunch.signIn(session) }
                #endif
        }
    }
}

struct RootView: View {
    @Environment(TVSession.self) private var session
    @Environment(PlaybackCenter.self) private var playback

    var body: some View {
        ZStack {
            Tokens.palette.bg.ignoresSafeArea()
            switch session.phase {
            case .connect: ConnectScreen()
            case .login(let server, let profile): LoginScreen(server: server, profile: profile)
            case .profiles: ProfilesScreen()
            case .jellyfinAddress(let server, let suggestion): JellyfinAddressScreen(server: server, suggestion: suggestion)
            case .ready:
                if let context = session.context {
                    SignedInView(context: context).id(context.account.token)
                }
            }
        }
    }
}

private struct SignedInView: View {
    let context: TVContext
    @Environment(TVSession.self) private var session
    @Environment(PlaybackCenter.self) private var playback
    @State private var home = HomeLayoutStore()

    var body: some View {
        @Bindable var playback = playback
        MainTabs(context: context)
            .environment(\.tvContext, context)
            .environment(\.imageSource, context.imageSource)
            .environment(home)
            .task { await home.followCloud() }
            .fullScreenCover(item: $playback.request) { request in
                PlayerScreen(request: request)
                    .environment(\.tvContext, context)
                    .environment(playback)
                    // A new request (remote control, next episode) replaces the running one.
                    .id(request.id)
            }
            .task { await session.validate() }
            .modifier(RemoteControl(context: context))
    }
}

private struct MainTabs: View {
    let context: TVContext
    @Environment(TVSession.self) private var session
    @Environment(PlaybackCenter.self) private var playback
    @State private var selection = "home"
    @State private var paths: [String: NavigationPath] = [:]

    var body: some View {
        TabView(selection: $selection) {
            Tab(value: "home") { stack("home") { HomeScreen() } } label: { Text("tv.tab.home") }
            Tab(value: "discover") { stack("discover") { DiscoverScreen() } } label: { Text("m.tab.discover") }
            Tab(value: "library") { stack("library") { LibraryScreen() } } label: { Text("m.tab.library") }
            Tab(value: "requests") { stack("requests") { RequestsScreen() } } label: { Text("m.tab.requests") }
            Tab(value: "search", role: .search) { stack("search") { SearchScreen() } }
            Tab(value: "settings") { stack("settings") { SettingsScreen() } } label: { Image(systemName: "gearshape").accessibilityLabel(Text("nav.settings")) }
        }
        .task(id: session.link) { await follow() }
        #if DEBUG
        .onAppear {
            if let tab = DebugLaunch.tab { selection = tab }
            if let route = DebugLaunch.route { paths[selection] = NavigationPath([TVRoute.media(route)]) }
            if let item = DebugLaunch.play { playback.play(item) }
        }
        #endif
    }

    private func follow() async {
        guard let link = session.link, link.profileID == context.account.id else { return }
        if link.plays {
            playback.play(link.itemID)
        } else if let item = try? await context.jellyfin.item(link.itemID) {
            if playback.request != nil { playback.finished() }
            selection = "home"
            paths["home"] = NavigationPath([TVRoute(item)])
        }
        guard !Task.isCancelled else { return }
        session.link = nil
    }

    private func stack(_ tab: String, @ViewBuilder _ root: () -> some View) -> some View {
        let path = Binding { paths[tab] ?? NavigationPath() } set: { paths[tab] = $0 }
        return NavigationStack(path: path) { root().tvDestinations() }
            .environment(\.openRoute, OpenRoute(path: path))
    }
}

extension View {
    /// Where every `TVRoute` leads; put on the root of each navigation stack.
    func tvDestinations() -> some View {
        navigationDestination(for: TVRoute.self) { route in
            switch route {
            case .media(let media): MediaScreen(route: media)
            case .libraryItem(let item): MediaScreen(item: item)
            case .person(let person): PersonScreen(route: person)
            case .library(let library): LibraryContentScreen(library: library)
            case .request(let record, let linksToTitle): RequestDetailScreen(record: record, linksToTitle: linksToTitle)
            }
        }
    }
}
