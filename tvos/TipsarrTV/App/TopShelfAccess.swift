import Foundation
import Security

/// What the Top Shelf extension needs to ask Jellyfin for the active profile's titles.
/// Kept in the Keychain of the app group, separate for each Apple TV user.
struct TopShelfAccess: Codable, Sendable, Equatable {
    var profileID: String
    var jellyfinURL: URL
    var token: String
    var userID: String
    var deviceID: String
    var deviceName: String

    var jellyfin: JellyfinClient {
        JellyfinClient(baseURL: jellyfinURL, device: JellyfinDevice(id: deviceID, name: deviceName), token: token, userID: userID)
    }

    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrAccessGroup as String: "group.com.brebond.tipsarr-app",
        kSecAttrService as String: "com.brebond.tipsarr-app.topshelf",
        kSecAttrAccount as String: "active",
    ] }

    static func load() -> TopShelfAccess? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TopShelfAccess.self, from: data)
    }

    /// Nil when nobody is signed in.
    @discardableResult static func save(_ access: TopShelfAccess?) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard let access else { return true }
        var item = query
        item[kSecValueData as String] = try? JSONEncoder().encode(access)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// A title chosen on the Top Shelf: `tipsarr-tv://play/<Jellyfin id>?profile=<id>`, or `open` for its page.
struct TopShelfLink: Equatable, Sendable {
    var itemID: String
    var profileID: String
    var plays: Bool

    init(itemID: String, profileID: String, plays: Bool) {
        self.itemID = itemID
        self.profileID = profileID
        self.plays = plays
    }

    init?(_ url: URL) {
        guard url.scheme == "tipsarr-tv", let action = url.host(), ["play", "open"].contains(action),
              let profile = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "profile" })?.value
        else { return nil }
        let id = url.lastPathComponent
        // Goes into Jellyfin's address: only what a Jellyfin id is made of.
        guard !id.isEmpty, id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        self.init(itemID: id, profileID: profile, plays: action == "play")
    }

    var url: URL? {
        var parts = URLComponents()
        parts.scheme = "tipsarr-tv"
        parts.host = plays ? "play" : "open"
        parts.path = "/" + itemID
        parts.queryItems = [URLQueryItem(name: "profile", value: profileID)]
        return parts.url
    }
}
