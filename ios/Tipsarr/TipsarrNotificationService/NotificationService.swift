import Foundation
import UserNotifications

/// Completes an alert before it shows. The push only carries an event, an id and the server's host name (nothing
/// private goes through the relay or Apple); the title, the names and the poster come from the person's own server.
/// Whenever something is missing or slow, the alert shows with the generic text it came with.
final class NotificationService: UNNotificationServiceExtension {
    private var alert: PendingAlert?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let alert = PendingAlert(content: request.content, handler: contentHandler)
        self.alert = alert
        let info = request.content.userInfo
        guard let event = info["event"] as? String, let id = info["id"] as? String, let server = info["server"] as? String else {
            alert.deliver(nil)
            return
        }
        work = Task {
            alert.deliver(await AlertFetcher().complete(event: event, id: id, server: server))
        }
    }

    /// The system is about to give up (about 30 s; the fetcher's own timeouts are much shorter).
    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        alert?.deliver(nil)
    }
}

/// The alert being completed. It is delivered once, by whichever comes first: the details or the system's deadline.
private final class PendingAlert: @unchecked Sendable {
    private let lock = NSLock()
    private let content: UNNotificationContent
    private var handler: ((UNNotificationContent) -> Void)?

    init(content: UNNotificationContent, handler: @escaping (UNNotificationContent) -> Void) {
        self.content = content
        self.handler = handler
    }

    /// nil shows the alert as it came.
    func deliver(_ details: CompletedAlert?) {
        lock.lock()
        let handler = self.handler
        self.handler = nil
        lock.unlock()
        handler?(details.flatMap(completed) ?? content)
    }

    private func completed(_ details: CompletedAlert) -> UNNotificationContent? {
        guard let copy = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        if let title = details.title { copy.title = title }
        copy.body = details.body
        if let poster = details.poster, let attachment = try? UNNotificationAttachment(identifier: "poster", url: poster) {
            copy.attachments = [attachment]
        }
        return copy
    }
}
