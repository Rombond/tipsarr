import UIKit
import UserNotifications

/// Receives the push token from the system and the user's taps on alerts.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in PushManager.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushManager.shared.didFailToRegister(error) }
    }

    /// Silent push (needs the remote-notification background mode): a request was handled elsewhere, its alert goes away.
    @MainActor
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let request = RequestAlerts.withdrawn(userInfo) else { return .noData }
        return await RequestAlerts.remove(requestID: request.id, server: request.server) ? .newData : .noData
    }

    /// While the app is open the alert still shows, as a banner.
    // On the main actor: the system calls the completion of these methods back, and UIKit insists that happens on the main thread.
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let event = info["event"] as? String, let id = info["id"] as? String else { return }
        PushManager.shared.tap = PushTap(event: event, id: id, server: info["server"] as? String)
    }
}
