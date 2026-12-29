import UIKit

enum Trailer {
    /// False when the YouTube app is not installed.
    @MainActor static func openYouTube(_ key: String) async -> Bool {
        guard let url = URL(string: "youtube://www.youtube.com/watch?v=\(key)") else { return false }
        return await UIApplication.shared.open(url)
    }
}
