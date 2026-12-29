import SwiftUI

/// Lets Jellyfin (other apps, Jarvis) start and drive playback on this Apple TV.
struct RemoteControl: ViewModifier {
    let context: TVContext
    func body(content: Content) -> some View { content }
}
