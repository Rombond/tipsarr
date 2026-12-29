import Foundation
import Observation
import TVServices

/// The signed-in person: one Tipsarr session (discovery, requests) and one Jellyfin session (library, playback),
/// both opened with the same user name and password. The password itself is never kept.
struct TVAccount: Codable, Sendable, Equatable, Identifiable {
    var serverURL: URL
    var token: String
    var jellyfinURL: URL
    var jellyfinToken: String
    var jellyfinUserID: String
    var profile: Profile

    /// The person's id, the same in Tipsarr and Jellyfin.
    var id: String { profile.id }
    var known: KnownProfile { KnownProfile(id: id, name: profile.name, serverURL: serverURL, jellyfinURL: jellyfinURL) }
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
        /// The profile is set when another Apple TV already has it.
        case login(Server, KnownProfile?)
        /// The Tipsarr sign-in worked but Jellyfin's address is unknown (or less safe than Tipsarr's): the person types it.
        case jellyfinAddress(Server, suggestion: String)
        /// Who is watching?
        case profiles
        case ready
    }

    private(set) var phase: Phase
    private(set) var account: TVAccount?
    /// Everyone signed in on this Apple TV.
    private(set) var accounts: [TVAccount]
    /// Profiles from the person's other Apple TVs that are not signed in here.
    private(set) var elsewhere: [KnownProfile] = []
    /// The profile to highlight in the picker, and to go back to.
    private(set) var last: TVAccount?
    /// Set when a saved session was refused, shown on the sign-in screen.
    private(set) var expired = false
    /// Chosen on the Top Shelf, until the signed-in screens follow it.
    var link: TopShelfLink?
    private var pending: (result: SignInResult, username: String, password: String)?

    private let deviceID: String

    init() {
        SyncedStore.start()
        deviceID = TVAccountStore.deviceID()
        accounts = TVAccountStore.load()
        phase = .connect
        let defaults = UserDefaults.standard
        if let old = TVAccountStore.loadFirstVersion() {
            if !accounts.contains(where: { $0.id == old.id }) { accounts.append(old) }
            defaults.set(old.id, forKey: "activeProfile")
            SyncedStore.save(old.known)
            if TVAccountStore.save(accounts) { TVAccountStore.deleteFirstVersion() }
        }
        readElsewhere()
        last = accounts.first { $0.id == defaults.string(forKey: "activeProfile") }
        // True when the Apple TV has several users: each one then finds their own profile again.
        // With a single user, whoever is in front of the TV has to say so.
        let perUser = TVUserManager().shouldStorePreferencesForCurrentUser
        if let last, perUser || accounts.count == 1 {
            activate(last)
        } else if !perUser, accounts.count == 1 {
            activate(accounts[0])
        } else if hasProfiles {
            phase = .profiles
        }
    }

    // MARK: Profiles

    var hasProfiles: Bool { !accounts.isEmpty || !elsewhere.isEmpty }

    private func readElsewhere() {
        elsewhere = SyncedStore.profiles().filter { known in !accounts.contains { $0.id == known.id } }
    }

    /// Profiles added on another Apple TV show up here.
    func followCloud() async {
        for await _ in SyncedStore.changes {
            readElsewhere()
            if phase == .connect, accounts.isEmpty, !elsewhere.isEmpty { phase = .profiles }
        }
    }

    func activate(_ account: TVAccount) {
        SyncedStore.use(profile: account.id)
        UserDefaults.standard.set(account.id, forKey: "activeProfile")
        RequestLookup.shared.reset()
        RequestMarks.shared.reset()
        expired = false
        last = account
        self.account = account
        phase = .ready
        shareWithTopShelf(account)
    }

    private func shareWithTopShelf(_ account: TVAccount?) {
        TopShelfAccess.save(account.map {
            TopShelfAccess(profileID: $0.id, jellyfinURL: $0.jellyfinURL, token: $0.jellyfinToken, userID: $0.jellyfinUserID,
                           deviceID: deviceID, deviceName: Self.deviceName)
        })
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// The title belongs to a profile: choosing it says who is watching.
    func open(_ url: URL) {
        guard let link = TopShelfLink(url), let owner = accounts.first(where: { $0.id == link.profileID }) else { return }
        if account?.id != owner.id { activate(owner) }
        self.link = link
    }

    /// Jellyfin's address, when someone already uses that Tipsarr server.
    func jellyfinURL(for server: URL) -> URL? {
        accounts.first { $0.serverURL == server }?.jellyfinURL ?? elsewhere.first { $0.serverURL == server }?.jellyfinURL
    }

    func showProfiles() {
        account = nil
        pending = nil
        phase = .profiles
    }

    /// Signs in a profile known from another Apple TV.
    func signIn(as profile: KnownProfile) async throws {
        phase = .login(try await status(of: profile.serverURL), profile)
    }

    /// Someone else: the server is most likely the same.
    func addProfile() async {
        guard let url = accounts.first?.serverURL ?? elsewhere.first?.serverURL, let server = try? await status(of: url) else {
            phase = .connect
            return
        }
        phase = .login(server, nil)
    }

    /// Takes a profile off this Apple TV and off the shared list.
    func remove(_ id: String) async {
        SyncedStore.removeProfile(id)
        let gone = accounts.first { $0.id == id }
        forget(id)
        if !hasProfiles { phase = .connect }
        if let gone { await end(gone) }
    }

    private func forget(_ id: String) {
        accounts.removeAll { $0.id == id }
        TVAccountStore.save(accounts)
        if last?.id == id {
            last = nil
            shareWithTopShelf(nil)
        }
        if account?.id == id { account = nil }
        readElsewhere()
    }

    private func end(_ account: TVAccount) async {
        let old = TVContext(account: account, device: device)
        await old.api.logout()
        await old.jellyfin.signOut()
    }

    var device: JellyfinDevice { JellyfinDevice(id: deviceID, name: Self.deviceName) }

    /// The name given to the Apple TV in tvOS, so Jellyfin tells several apart. `UIDevice.name` only says "Apple TV";
    /// the network name is made from the real one ("Living-Room.local").
    nonisolated static let deviceName: String = {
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
        guard let old = account else { return }
        expired = true
        forget(old.id)
        do {
            phase = .login(try await status(of: old.serverURL), old.known)
        } catch {
            phase = hasProfiles ? .profiles : .connect
        }
    }

    // MARK: Sign-in

    func connect(to address: String) async throws {
        phase = .login(try await status(of: try await Self.resolve(address)), nil)
    }

    func backToConnect() {
        pending = nil
        expired = false
        phase = .connect
    }

    func leaveConnect() { if hasProfiles { phase = .profiles } }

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
        finish(TVAccount(serverURL: server.url, token: pending.result.token, jellyfinURL: jellyfinURL,
                       jellyfinToken: signedIn.token ?? "", jellyfinUserID: signedIn.userID, profile: pending.result.profile))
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

    /// The profile stays in the list, to sign in again.
    func signOut() async {
        guard let old = account else { return }
        forget(old.id)
        phase = hasProfiles ? .profiles : .connect
        await end(old)
    }

    func finish(_ account: TVAccount) {
        save(account)
        readElsewhere()
        activate(account)
    }

    private func save(_ account: TVAccount) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) { accounts[index] = account } else { accounts.append(account) }
        if self.account?.id == account.id { self.account = account }
        TVAccountStore.save(accounts)
        SyncedStore.save(account.known)
    }
}
