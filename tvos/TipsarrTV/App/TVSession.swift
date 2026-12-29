import Foundation
import Observation
import Security

/// The signed-in person: one Tipsarr session (discovery, requests) and one Jellyfin session (library, playback),
/// both opened with the same user name and password. The password itself is never kept.
struct TVAccount: Codable, Sendable, Equatable {
    var serverURL: URL
    var token: String
    var jellyfinURL: URL
    var jellyfinToken: String
    var jellyfinUserID: String
    var profile: Profile
}

/// What signed-in screens use.
struct TVContext: Sendable, Equatable {
    var account: TVAccount
    var device: JellyfinDevice

    var api: TipsarrAPI { TipsarrAPI(serverURL: account.serverURL, token: account.token) }
    var jellyfin: JellyfinClient {
        JellyfinClient(baseURL: account.jellyfinURL, device: device, token: account.jellyfinToken, userID: account.jellyfinUserID)
    }
    var profile: Profile { account.profile }
    var imageSource: ImageSource { ImageSource(serverURL: account.serverURL, token: account.token) }
}

@MainActor @Observable
final class TVSession {
    enum Phase: Equatable {
        case connect
        case login(Server)
        /// The Tipsarr sign-in worked but Jellyfin's address is unknown (or less safe than Tipsarr's): the person types it.
        case jellyfinAddress(Server, suggestion: String)
        case ready
    }

    private(set) var phase: Phase
    private(set) var account: TVAccount?
    /// Set when a saved session was refused, shown on the sign-in screen.
    private(set) var expired = false
    private var pending: (result: SignInResult, username: String, password: String)?

    private let deviceID: String

    init() {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: "deviceID") {
            deviceID = id
        } else {
            deviceID = UUID().uuidString
            defaults.set(deviceID, forKey: "deviceID")
        }
        account = TVAccountStore.load()
        // A saved account opens the app at once; `validate` checks it afterwards.
        phase = .connect
        if account != nil { phase = .ready }
    }

    var device: JellyfinDevice { JellyfinDevice(id: deviceID, name: Self.deviceName) }

    /// The name given to the Apple TV in tvOS, so Jellyfin tells several apart. `UIDevice.name` only says "Apple TV";
    /// the network name is made from the real one ("Living-Room.local").
    private static let deviceName: String = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return "Apple TV" }
        let host = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        let name = (host.split(separator: ".").first.map(String.init) ?? "").replacingOccurrences(of: "-", with: " ")
        return name.isEmpty || name.lowercased() == "localhost" ? "Apple TV" : name
    }()

    var context: TVContext? {
        account.map { TVContext(account: $0, device: device) }
    }

    /// Checks the saved sessions after the app is on screen. Network trouble never signs the person out.
    func validate() async {
        guard let account, let context else { return }
        do {
            var updated = account
            updated.profile = try await context.api.me()
            guard self.account == account else { return }
            if updated != account { save(updated) }
        } catch where APIError.from(error).isUnauthorized {
            return await expire()
        } catch {}
        do {
            _ = try await context.jellyfin.resume(limit: 1)
        } catch JellyfinError.unauthorized {
            await expire()
        } catch {}
    }

    private func expire() async {
        guard let url = account?.serverURL else { return }
        expired = true
        clearAccount()
        do {
            phase = .login(try await status(of: url))
        } catch {
            phase = .connect
        }
    }

    // MARK: Sign-in

    func connect(to address: String) async throws {
        phase = .login(try await status(of: try await Self.resolve(address)))
    }

    func backToConnect() {
        pending = nil
        phase = .connect
    }

    private func status(of url: URL) async throws -> Server {
        Server(url: url, status: try await TipsarrAPI(serverURL: url, token: nil).status())
    }

    /// `host` alone tries https first, then http (home servers often have no certificate).
    private static func resolve(_ address: String) async throws -> URL {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") {
            guard let url = URL(string: text), url.host() != nil else { throw APIError.unreachable }
            return url
        }
        for scheme in ["https", "http"] {
            guard let url = URL(string: "\(scheme)://\(text)"), url.host() != nil else { continue }
            if (try? await TipsarrAPI(serverURL: url, token: nil).status()) != nil { return url }
        }
        throw APIError.unreachable
    }

    func signIn(server: Server, username: String, password: String) async throws {
        let result = try await TipsarrAPI(serverURL: server.url, token: nil)
            .signIn(username: username, password: password, deviceName: device.name)
        pending = (result, username, password)
        let api = TipsarrAPI(serverURL: server.url, token: result.token)
        let found = await Self.jellyfinURL(api)
        // Never send the password over plain http because an https server said so: ask first.
        if let found, !(server.url.scheme == "https" && found.scheme != "https") {
            do {
                return try await finishSignIn(server: server, jellyfinURL: found)
            } catch {}
        }
        phase = .jellyfinAddress(server, suggestion: found?.absoluteString ?? "")
    }

    func useJellyfin(address: String, server: Server) async throws {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard let url = URL(string: text), url.host() != nil else { throw JellyfinError.unreachable }
        try await finishSignIn(server: server, jellyfinURL: url)
    }

    private func finishSignIn(server: Server, jellyfinURL: URL) async throws {
        guard let pending else { return backToConnect() }
        let client = JellyfinClient(baseURL: jellyfinURL, device: device)
        try await client.ping()
        let signedIn = try await client.signIn(username: pending.username, password: pending.password)
        self.pending = nil
        expired = false
        save(TVAccount(serverURL: server.url, token: pending.result.token, jellyfinURL: jellyfinURL,
                       jellyfinToken: signedIn.token ?? "", jellyfinUserID: signedIn.userID, profile: pending.result.profile))
        phase = .ready
    }

    /// Tipsarr gives the address of Jellyfin in the "Play" link of any title of the library:
    /// `https://jellyfin.example.org/web/#/details?id=...`.
    private static func jellyfinURL(_ api: TipsarrAPI) async -> URL? {
        guard let item = try? await api.library(LibraryFilters(), page: 1, pageSize: 1).items.first,
              let link = try? await api.detail(item.type, id: item.tmdbId).watchURL,
              let end = link.absoluteString.range(of: "/web/") else { return nil }
        return URL(string: String(link.absoluteString[..<end.lowerBound]))
    }

    // MARK: Account

    func signOut() async {
        let old = context
        clearAccount()
        phase = .connect
        if let old {
            await old.api.logout()
            await old.jellyfin.signOut()
        }
    }

    private func save(_ account: TVAccount) {
        self.account = account
        TVAccountStore.save(account)
    }

    private func clearAccount() {
        account = nil
        TVAccountStore.delete()
    }
}

/// The account in the Keychain (it holds session tokens).
enum TVAccountStore {
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.brebond.tipsarr-tv.account",
        kSecAttrAccount as String: "active",
    ] }

    static func load() -> TVAccount? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TVAccount.self, from: data)
    }

    static func save(_ account: TVAccount) {
        guard let data = try? JSONEncoder().encode(account) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
