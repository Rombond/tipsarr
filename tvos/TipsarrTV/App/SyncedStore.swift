import Foundation

/// A profile as the other Apple TVs know it. Never a token or a password: iCloud key-value storage is not made for secrets.
struct KnownProfile: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var serverURL: URL
    var jellyfinURL: URL
}

/// Settings and profiles shared by the Apple TVs of one Apple account, through iCloud. The preferences keep a copy.
enum SyncedStore {
    private static var cloud: NSUbiquitousKeyValueStore { .default }
    private static let profilePrefix = "profile."

    /// Changes made on another Apple TV.
    static var changes: AsyncStream<Void> {
        AsyncStream { continuation in
            let observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: nil
            ) { _ in continuation.yield() }
            nonisolated(unsafe) let token = observer
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }

    static func start() { cloud.synchronize() }

    // MARK: Profiles

    static func profiles() -> [KnownProfile] {
        cloud.dictionaryRepresentation
            .filter { $0.key.hasPrefix(profilePrefix) }
            .compactMap { ($0.value as? Data).flatMap { try? JSONDecoder().decode(KnownProfile.self, from: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func save(_ profile: KnownProfile) {
        guard let data = try? JSONEncoder().encode(profile), cloud.data(forKey: profilePrefix + profile.id) != data else { return }
        cloud.set(data, forKey: profilePrefix + profile.id)
        cloud.synchronize()
    }

    static func removeProfile(_ id: String) {
        cloud.removeObject(forKey: profilePrefix + id)
        cloud.synchronize()
    }

    // MARK: Settings of the active profile

    /// Whose settings are read and written.
    static func use(profile id: String) { UserDefaults.standard.set(id, forKey: "settingsProfile") }

    private static func scoped(_ key: String) -> String { "\(UserDefaults.standard.string(forKey: "settingsProfile") ?? "").\(key)" }

    static func value<T: Decodable>(_ key: String) -> T? {
        let data = cloud.data(forKey: scoped(key)) ?? UserDefaults.standard.data(forKey: scoped(key)) ?? UserDefaults.standard.data(forKey: key)
        return data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func set(_ value: some Encodable, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: scoped(key))
        cloud.set(data, forKey: scoped(key))
        cloud.synchronize()
    }
}
