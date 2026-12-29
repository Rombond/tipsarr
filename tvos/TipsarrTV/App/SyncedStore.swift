import Foundation

/// A profile as the other Apple TVs know it. Never a token or a password: iCloud key-value storage is not made for secrets.
struct KnownProfile: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var serverURL: URL
    var jellyfinURL: URL
}

/// Settings and profiles shared by the Apple TVs of one Apple account, through iCloud.
/// The preferences hold what this Apple TV uses; every change is sent, and what other Apple TVs send is copied in.
enum SyncedStore {
    /// The last Apple TV that sent something.
    struct Stamp: Codable, Equatable, Sendable {
        var device: String
        var date: Date
    }

    private static var cloud: NSUbiquitousKeyValueStore { .default }
    private static let profilePrefix = "profile."
    private static let stampKey = "lastChange"
    private static let arrived = Notification.Name("SyncedStoreArrived")

    /// Something came from iCloud and is ready to be read.
    static var changes: AsyncStream<Void> {
        AsyncStream { continuation in
            let observer = NotificationCenter.default.addObserver(forName: arrived, object: nil, queue: nil) { _ in continuation.yield() }
            nonisolated(unsafe) let token = observer
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }

    static func start() {
        _ = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: nil) { _ in
            copyIn()
        }
        cloud.synchronize()
        copyIn()
    }

    /// Settings from iCloud replace those of this Apple TV.
    private static func copyIn() {
        for (key, value) in cloud.dictionaryRepresentation where !key.hasPrefix(profilePrefix) && key != stampKey {
            if let data = value as? Data { UserDefaults.standard.set(data, forKey: key) }
        }
        NotificationCenter.default.post(name: arrived, object: nil)
    }

    private static func sent() {
        cloud.set(try? JSONEncoder().encode(Stamp(device: TVSession.deviceName, date: .now)), forKey: stampKey)
        cloud.synchronize()
    }

    // MARK: By hand

    static var stamp: Stamp? { cloud.data(forKey: stampKey).flatMap { try? JSONDecoder().decode(Stamp.self, from: $0) } }

    /// Whether iCloud holds Home rows for the profile in use, and whether they are the ones of this Apple TV.
    static func homeState() -> (saved: Bool, same: Bool) {
        let theirs = cloud.data(forKey: scoped("home")).flatMap { try? JSONDecoder().decode(HomeLayout.self, from: $0) }
        let ours: HomeLayout = value("home") ?? HomeLayout()
        return (theirs != nil, theirs == ours)
    }

    /// Sends everything this Apple TV has. False when iCloud is not available.
    static func sendAll(_ profiles: [KnownProfile]) -> Bool {
        for profile in profiles { cloud.set(try? JSONEncoder().encode(profile), forKey: profilePrefix + profile.id) }
        let owners = profiles.map { $0.id + "." }
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where owners.contains(where: key.hasPrefix) {
            if let data = value as? Data { cloud.set(data, forKey: key) }
        }
        sent()
        return cloud.synchronize()
    }

    /// Replaces the settings of this Apple TV by those in iCloud. False when iCloud is not available.
    static func fetchAll() async -> Bool {
        guard cloud.synchronize() else { return false }
        // tvOS fetches in its own time; what arrives later is copied in too.
        try? await Task.sleep(for: .seconds(2))
        copyIn()
        return true
    }

    // MARK: Profiles

    static func profiles() -> [KnownProfile] {
        cloud.dictionaryRepresentation
            .filter { $0.key.hasPrefix(profilePrefix) }
            .compactMap { ($0.value as? Data).flatMap { try? JSONDecoder().decode(KnownProfile.self, from: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func save(_ profile: KnownProfile) {
        let key = profilePrefix + profile.id
        // Compared as values: the same profile does not always encode to the same bytes.
        let saved = cloud.data(forKey: key).flatMap { try? JSONDecoder().decode(KnownProfile.self, from: $0) }
        guard saved != profile, let data = try? JSONEncoder().encode(profile) else { return }
        cloud.set(data, forKey: key)
        sent()
    }

    static func removeProfile(_ id: String) {
        cloud.removeObject(forKey: profilePrefix + id)
        sent()
    }

    // MARK: Settings of the active profile

    /// Whose settings are read and written.
    static func use(profile id: String) { UserDefaults.standard.set(id, forKey: "settingsProfile") }

    private static func scoped(_ key: String) -> String { "\(UserDefaults.standard.string(forKey: "settingsProfile") ?? "").\(key)" }

    static func value<T: Decodable>(_ key: String) -> T? {
        let data = UserDefaults.standard.data(forKey: scoped(key)) ?? UserDefaults.standard.data(forKey: key)
        return data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func set(_ value: some Encodable, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: scoped(key))
        cloud.set(data, forKey: scoped(key))
        sent()
    }
}
