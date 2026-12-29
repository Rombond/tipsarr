#if DEBUG
import Foundation

/// Development only: environment variables that skip the typing, so a simulator can be driven from the terminal.
/// `SIMCTL_CHILD_TV_SERVER=http://localhost:8089 SIMCTL_CHILD_TV_USER=alice SIMCTL_CHILD_TV_PASSWORD=test xcrun simctl launch ...`
/// `TV_TAB` picks the first tab, `TV_OPEN=movie:1` pushes a title on it, `TV_PLAY=<Jellyfin item id>` starts playback.
enum DebugLaunch {
    private static func value(_ name: String) -> String? { ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 } }

    static var tab: String? { value("TV_TAB") }

    static var route: MediaRoute? {
        guard let parts = value("TV_OPEN")?.split(separator: ":"), parts.count == 2,
              let type = MediaType(rawValue: String(parts[0])), let id = Int(parts[1]) else { return nil }
        return MediaRoute(type: type, tmdbId: id, title: "")
    }

    static var play: String? { value("TV_PLAY") }

    /// `TV_QUERY` fills the search field.
    static var query: String? { value("TV_QUERY") }

    @MainActor static func signIn(_ session: TVSession) async {
        guard session.account == nil, let server = value("TV_SERVER"), let user = value("TV_USER") else { return }
        if session.roomName.isEmpty { session.setRoom(value("TV_ROOM") ?? "Salon") }
        do {
            try await session.connect(to: server)
            guard case .login(let found) = session.phase else { return }
            try await session.signIn(server: found, username: user, password: value("TV_PASSWORD") ?? "")
        } catch { print("[debug] sign-in failed: \(error)") }
    }
}
#endif
