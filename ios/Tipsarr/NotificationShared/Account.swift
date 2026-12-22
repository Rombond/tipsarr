import Foundation

/// One signed-in user on one server. The token lives in the Keychain with the rest.
struct Account: Codable, Identifiable, Hashable, Sendable {
    var id: String { Self.makeID(server: serverURL, userID: userID) }
    var serverURL: URL
    var userID: String
    var name: String
    var token: String
    var lastUsed: Date

    static func makeID(server: URL, userID: String) -> String {
        "\(server.host() ?? server.absoluteString)|\(userID)"
    }

    /// `host` or `host:port`, how a push names a server: the app registers with it and the alert brings it back.
    static func serverKey(_ url: URL) -> String {
        (url.host() ?? "").lowercased() + (url.port.map { ":\($0)" } ?? "")
    }
}

/// Language of the alerts (what the app told the server), left by the app for the notification extension.
enum AlertLanguage {
    private static let key = "alertLanguage"

    static var current: String? {
        get { UserDefaults(suiteName: KeychainStore.sharedGroup)?.string(forKey: key) }
        set { UserDefaults(suiteName: KeychainStore.sharedGroup)?.set(newValue, forKey: key) }
    }
}
