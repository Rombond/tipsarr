import Foundation
import UserNotifications

/// Removes the "New request" alerts of requests that were handled elsewhere: on the server's silent push, and when
/// the app is open, for the pushes that never arrived (iOS may delay or drop them, and a force-quit app gets none).
/// Other alerts stay.
enum RequestAlerts {
    static let event = "request.created"

    /// A delivered new-request alert, reduced to what crosses actors.
    struct Delivered: Sendable {
        /// Identifier of the notification in Notification Center.
        var identifier: String
        var requestID: String
        /// Server the alert is about; nil for alerts that do not say.
        var server: String?

        func isFrom(_ key: String) -> Bool { server.map { $0.lowercased() == key.lowercased() } ?? true }
    }

    /// The request a silent push is about: it names the event of the alert to remove, but has nothing to show.
    static func withdrawn(_ userInfo: [AnyHashable: Any]) -> (id: String, server: String?)? {
        let aps = userInfo["aps"] as? [String: Any]
        guard aps?["alert"] == nil, userInfo["event"] as? String == event,
              let id = userInfo["id"] as? String, !id.isEmpty else { return nil }
        return (id, userInfo["server"] as? String)
    }

    /// Removes the alert of one request. No network: this runs while the app is woken in the background.
    static func remove(requestID: String, server: String?) async -> Bool {
        let identifiers = await delivered()
            .filter { alert in alert.requestID == requestID && (server.map { alert.isFrom($0) } ?? true) }
            .map(\.identifier)
        guard !identifiers.isEmpty else { return false }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        // The removal is asynchronous: a second read lets it finish before the system suspends the app again.
        _ = await delivered()
        return true
    }

    /// Asks the server about each new-request alert still shown; no alert, no call. For people who manage requests.
    /// `onlyAccount`: no other account on this device, so an alert that names no server is this one's.
    static func cleanUp(account: Account, onlyAccount: Bool) async {
        let server = await PushManager.serverKey(account.serverURL)
        let alerts = await delivered().filter { $0.isFrom(server) }
        guard !alerts.isEmpty else { return }
        let api = TipsarrAPI(serverURL: account.serverURL, token: account.token)
        var handled: [String] = []
        for alert in alerts {
            do {
                if try await api.request(id: alert.requestID).state != .requested { handled.append(alert.identifier) }
            } catch {
                let error = APIError.from(error)
                if error == .unreachable { break }
                // Deleted. Another account's server would say the same, so only when the alert is known to be from this one.
                if error.status == 404, error.code == "not_found", alert.server != nil || onlyAccount { handled.append(alert.identifier) }
            }
        }
        if !handled.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: handled) }
    }

    /// The new-request alerts in Notification Center. Read through the callback, so no `UNNotification` crosses actors.
    private static func delivered() async -> [Delivered] {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                continuation.resume(returning: notifications.compactMap { notification in
                    let info = notification.request.content.userInfo
                    guard info["event"] as? String == event, let id = info["id"] as? String else { return nil }
                    return Delivered(identifier: notification.request.identifier, requestID: id, server: info["server"] as? String)
                })
            }
        }
    }
}
