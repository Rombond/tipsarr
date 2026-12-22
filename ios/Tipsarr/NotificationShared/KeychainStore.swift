import Foundation
import Security

/// One generic-password item per account (JSON of `Account`), in the keychain group the app shares with its
/// notification extension. The App Group doubles as that group, so no Keychain Sharing entitlement is needed.
enum KeychainStore {
    private static let service = "com.brebond.tipsarr.account"
    static let sharedGroup = "group.com.brebond.tipsarr-app"

    private struct Item {
        var account: Account
        /// `kSecAttrAccount` of the item.
        var key: String
        var group: String?

        /// Written by a version older than the shared group, in the app's own group.
        var isPrivate: Bool { group != nil && group != KeychainStore.sharedGroup }
    }

    /// Every account, once: when both groups hold it, the copy used last wins.
    static func all() -> [Account] {
        var newest: [String: Account] = [:]
        for account in items().map(\.account) {
            if let known = newest[account.id], known.lastUsed >= account.lastUsed { continue }
            newest[account.id] = account
        }
        return Array(newest.values)
    }

    @discardableResult
    static func save(_ account: Account) -> Bool {
        guard let data = try? JSONEncoder().encode(account) else { return false }
        if saveShared(data, key: account.id) {
            items().filter { $0.isPrivate && $0.key == account.id }.forEach(remove)
            return true
        }
        // No shared group (a build signed without the App Group): the app's own group, as before.
        return write(data, key: account.id, group: nil)
    }

    static func delete(_ account: Account) {
        SecItemDelete(query(key: account.id, group: nil) as CFDictionary) // every group
    }

    /// Moves the accounts of older versions to the shared group. An old item goes only once its copy is saved and read
    /// back, so nobody is signed out when this fails or stops halfway: `all()` reads both groups, the next launch resumes.
    static func moveToSharedGroup() {
        let stored = items()
        for old in stored where old.isPrivate {
            let shared = stored.first { $0.group == sharedGroup && $0.key == old.key }
            if let shared, shared.account.lastUsed >= old.account.lastUsed {
                remove(old)
                continue
            }
            guard let data = try? JSONEncoder().encode(old.account), saveShared(data, key: old.key) else { continue }
            remove(old)
        }
    }

    // MARK: Items

    /// No group means every group the caller can read (the extension only sees the shared one).
    private static func query(key: String?, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let key { query[kSecAttrAccount as String] = key }
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private static func items() -> [Item] {
        var search = query(key: nil, group: nil)
        search[kSecReturnAttributes as String] = true
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let rows = result as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let data = row[kSecValueData as String] as? Data,
                  let account = try? JSONDecoder().decode(Account.self, from: data) else { return nil }
            return Item(account: account, key: row[kSecAttrAccount as String] as? String ?? account.id,
                        group: row[kSecAttrAccessGroup as String] as? String)
        }
    }

    /// True once the shared group holds exactly `data`.
    private static func saveShared(_ data: Data, key: String) -> Bool {
        guard write(data, key: key, group: sharedGroup) else { return false }
        var search = query(key: key, group: sharedGroup)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        return SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess && result as? Data == data
    }

    private static func write(_ data: Data, key: String, group: String?) -> Bool {
        let match = query(key: key, group: group)
        let update = SecItemUpdate(match as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        var add = match
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Only in the item's own group: the copy in the other one stays.
    private static func remove(_ item: Item) {
        guard let group = item.group else { return }
        SecItemDelete(query(key: item.key, group: group) as CFDictionary)
    }
}
