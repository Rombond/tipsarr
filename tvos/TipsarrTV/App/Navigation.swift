import Observation
import SwiftUI

/// Everything a screen can push. Destinations are registered once, in `tvDestinations()`.
enum TVRoute: Hashable {
    /// A title by its TMDB id, in the library or not.
    case media(MediaRoute)
    /// A Jellyfin title without a TMDB id (playable, but nothing to request), or an episode: its show opens on it.
    case libraryItem(JFItem)
    case person(PersonRoute)
    /// A Jellyfin library, saga or folder.
    case library(JFLibrary)
    /// `linksToTitle` is false when the title page opened it.
    case request(RequestRecord, linksToTitle: Bool)
}

/// Asks for playback from anywhere; `RootView` shows the player over the app.
struct PlaybackRequest: Identifiable, Equatable {
    let id = UUID()
    /// A movie or an episode (never a show).
    var itemID: String
    /// Seconds; nil resumes where Jellyfin says.
    var startAt: Double?
    /// Remote control only: tracks asked for by `PlayNow`, as Jellyfin stream indexes.
    var audioIndex: Int?
    var subtitleIndex: Int?
    /// The version of the title; nil plays the usual one.
    var sourceID: String?
}

@MainActor @Observable
final class PlaybackCenter {
    var request: PlaybackRequest?
    /// Goes up when playback ends, so screens can reload progress.
    private(set) var finishedCount = 0

    func play(_ itemID: String, startAt: Double? = nil, audioIndex: Int? = nil, subtitleIndex: Int? = nil,
              sourceID: String? = nil) {
        request = PlaybackRequest(itemID: itemID, startAt: startAt, audioIndex: audioIndex, subtitleIndex: subtitleIndex, sourceID: sourceID)
    }

    func finished() {
        request = nil
        finishedCount += 1
    }
}

/// Pushes on the showing tab's stack, for controls that only have an action (tiles, menu items).
struct OpenRoute {
    var path: Binding<NavigationPath>?
    @MainActor func callAsFunction(_ route: TVRoute) { path?.wrappedValue.append(route) }
}

extension EnvironmentValues {
    @Entry var openRoute = OpenRoute()

    /// Set on every signed-in screen.
    @Entry var tvContext: TVContext? = nil
}
