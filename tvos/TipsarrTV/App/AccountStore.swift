import Foundation
import Security

/// The accounts of this Apple TV, in the Keychain all its users share (they hold session tokens).
/// tvOS never syncs the Keychain: tokens stay on this Apple TV.
enum TVAccountStore {
    static func load() -> [TVAccount] {
        read("accounts").flatMap { try? JSONDecoder().decode([TVAccount].self, from: $0) } ?? []
    }

    @discardableResult static func save(_ accounts: [TVAccount]) -> Bool {
        guard let data = try? JSONEncoder().encode(accounts) else { return false }
        return write(data, "accounts")
    }

    /// One id for the Apple TV, whoever uses it: home assistants target it.
    static func deviceID() -> String {
        if let data = read("device"), let id = String(data: data, encoding: .utf8) { return id }
        // Kept in the preferences by the first versions.
        let id = UserDefaults.standard.string(forKey: "deviceID") ?? UUID().uuidString
        UserDefaults.standard.set(id, forKey: "deviceID")
        write(Data(id.utf8), "device")
        return id
    }

    /// The only account of the first versions, taken over once.
    static func loadFirstVersion() -> TVAccount? {
        var search = firstVersion
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TVAccount.self, from: data)
    }

    static func deleteFirstVersion() { SecItemDelete(firstVersion as CFDictionary) }

    private static var firstVersion: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.brebond.tipsarr-tv.account",
        kSecAttrAccount as String: "active",
    ] }

    private static func query(_ name: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.brebond.tipsarr-tv.shared",
        kSecAttrAccount as String: name,
        kSecUseUserIndependentKeychain as String: true,
    ] }

    private static func read(_ name: String) -> Data? {
        var search = query(name)
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult private static func write(_ data: Data, _ name: String) -> Bool {
        SecItemDelete(query(name) as CFDictionary)
        var item = query(name)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
