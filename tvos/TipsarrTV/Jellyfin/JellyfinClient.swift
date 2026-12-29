import Foundation

enum JellyfinError: Error, Equatable {
    case unauthorized
    case unreachable
    case http(Int)
    case invalidResponse
}

/// How this Apple TV introduces itself to Jellyfin. The name is what remote controls (and Jarvis) see.
struct JellyfinDevice: Sendable, Equatable {
    var id: String
    var name: String
}

/// The few Jellyfin calls the app needs. Tipsarr stays the source for discovery and requests.
struct JellyfinClient: Sendable, Equatable {
    static let clientName = "Tipsarr TV"
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    let baseURL: URL
    let device: JellyfinDevice
    var token: String?
    var userID: String = ""

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Value of the `Authorization` header; also needed by the player for its own HTTP calls.
    var authorization: String {
        var parts = [("Client", Self.clientName), ("Device", device.name), ("DeviceId", device.id), ("Version", Self.version)]
        if let token { parts.append(("Token", token)) }
        return "MediaBrowser " + parts.map { key, value in
            "\(key)=\"\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")\""
        }.joined(separator: ", ")
    }

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        let url = baseURL.appending(path: path)
        guard !query.isEmpty else { return url }
        return url.appending(queryItems: query.sorted { $0.key < $1.key }.map(URLQueryItem.init))
    }

    func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw JellyfinError.unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw JellyfinError.invalidResponse }
        if status == 401 { throw JellyfinError.unauthorized }
        guard (200..<300).contains(status) else { throw JellyfinError.http(status) }
        return data
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try Self.decode(await send("GET", path, query: query))
    }

    func post<T: Decodable>(_ path: String, query: [String: String] = [:], json: [String: Any] = [:]) async throws -> T {
        try Self.decode(await send("POST", path, query: query, body: JSONSerialization.data(withJSONObject: json)))
    }

    private static func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw JellyfinError.invalidResponse }
    }

    // MARK: Account

    /// The address answers like a Jellyfin server.
    func ping() async throws {
        struct Info: Decodable { var Id: String }
        let _: Info = try await get("System/Info/Public")
    }

    /// Returns a client signed in as this person.
    func signIn(username: String, password: String) async throws -> JellyfinClient {
        struct Result: Decodable {
            struct User: Decodable { var Id: String }
            var AccessToken: String
            var User: User
        }
        let result: Result = try await post("Users/AuthenticateByName", json: ["Username": username, "Pw": password])
        var signedIn = self
        signedIn.token = result.AccessToken
        signedIn.userID = result.User.Id
        return signedIn
    }

    func signOut() async { _ = try? await send("POST", "Sessions/Logout") }

    // MARK: Library

    /// With `RecursiveItemCount`, Jellyfin also gives how much of a show was watched.
    static let fields = "Overview,Genres,ProviderIds,MediaSources,RecursiveItemCount"

    func item(_ id: String) async throws -> JFItem {
        try await get("Items/\(id)", query: ["userId": userID])
    }

    /// Movies and episodes the person started.
    func resume(limit: Int = 12) async throws -> [JFItem] {
        let page: JFItems = try await get("UserItems/Resume", query: [
            "userId": userID, "limit": "\(limit)", "mediaTypes": "Video", "fields": Self.fields])
        return page.items
    }

    /// The next episode of each show being watched.
    func nextUp(limit: Int = 12, seriesID: String? = nil) async throws -> [JFItem] {
        var query = ["userId": userID, "limit": "\(limit)", "fields": Self.fields, "enableResumable": seriesID == nil ? "false" : "true"]
        if let seriesID { query["seriesId"] = seriesID }
        let page: JFItems = try await get("Shows/NextUp", query: query)
        return page.items
    }

    /// Newest titles, of the whole server or of one library. `kind` is a Jellyfin type, such as "Movie" or "Series".
    func latest(_ kind: String, in library: String? = nil, limit: Int = 20) async throws -> [JFItem] {
        var query = [
            "userId": userID, "recursive": "true", "includeItemTypes": kind, "limit": "\(limit)",
            "sortBy": kind == "Series" ? "DateLastContentAdded,SortName" : "DateCreated,SortName", "sortOrder": "Descending",
            "collapseBoxSetItems": "false", "fields": Self.fields]
        if let library { query["parentId"] = library }
        let page: JFItems = try await get("Items", query: query)
        return page.items
    }

    /// The titles with a heart in Jellyfin.
    func favorites(limit: Int = 30) async throws -> [JFItem] {
        let page: JFItems = try await get("Items", query: [
            "userId": userID, "recursive": "true", "includeItemTypes": "Movie,Series,Episode", "filters": "IsFavorite", "limit": "\(limit)",
            "sortBy": "SortName", "collapseBoxSetItems": "false", "fields": Self.fields])
        return page.items
    }

    func seasons(_ seriesID: String) async throws -> [JFItem] {
        let page: JFItems = try await get("Shows/\(seriesID)/Seasons", query: ["userId": userID])
        return page.items
    }

    func episodes(_ seriesID: String, seasonID: String? = nil) async throws -> [JFItem] {
        var query = ["userId": userID, "fields": Self.fields]
        if let seasonID { query["seasonId"] = seasonID }
        let page: JFItems = try await get("Shows/\(seriesID)/Episodes", query: query)
        return page.items
    }

    func setPlayed(_ played: Bool, itemID: String) async throws {
        _ = try await send(played ? "POST" : "DELETE", "UserPlayedItems/\(itemID)", query: ["userId": userID])
    }

    // MARK: Images

    enum ImageKind: String { case primary = "Primary", backdrop = "Backdrop", logo = "Logo", thumb = "Thumb" }

    func imageURL(_ item: JFItem, _ kind: ImageKind, maxWidth: Int) -> URL? {
        let source: (id: String, tag: String)? = switch kind {
        case .backdrop:
            if let tag = item.backdropImageTags?.first { (item.id, tag) }
            else if let id = item.parentBackdropItemId, let tag = item.parentBackdropImageTags?.first { (id, tag) }
            else { nil }
        default: item.imageTags?[kind.rawValue].map { (item.id, $0) }
        }
        guard let source else { return nil }
        return url("Items/\(source.id)/Images/\(kind.rawValue)", ["tag": source.tag, "maxWidth": "\(maxWidth)", "quality": "90"])
    }

    /// The wide artwork of the movie or of the show: a still of the episode does not say which show it is.
    func wideURL(_ item: JFItem) -> URL? {
        (item.isEpisode ? nil : imageURL(item, .thumb, maxWidth: 840))
            ?? imageURL(item, .backdrop, maxWidth: 840) ?? imageURL(item, .primary, maxWidth: 840)
    }

    /// Trailers kept next to the movie on the server.
    func localTrailers(_ id: String) async throws -> [JFItem] {
        try await get("Items/\(id)/LocalTrailers", query: ["userId": userID])
    }

    /// The poster (2:3); an episode shows its show's.
    func posterURL(_ item: JFItem, maxWidth: Int = 500) -> URL? {
        if item.isEpisode, let id = item.seriesId, let tag = item.seriesPrimaryImageTag {
            return url("Items/\(id)/Images/Primary", ["tag": tag, "maxWidth": "\(maxWidth)", "quality": "90"])
        }
        return imageURL(item, .primary, maxWidth: maxWidth)
    }
}
