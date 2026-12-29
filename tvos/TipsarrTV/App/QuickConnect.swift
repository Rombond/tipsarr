import Foundation

/// Signing in without typing: the person approves a code in Jellyfin, on their phone. The one approval opens both sessions:
/// once Jellyfin knows this Apple TV, it approves Tipsarr's own code itself.
struct QuickConnect: Sendable {
    struct Code: Sendable, Equatable {
        var code: String
        fileprivate var secret: String
        /// Jellyfin's page with the code already filled in.
        var link: String
    }

    let server: URL
    let jellyfin: JellyfinClient

    private static let session = URLSession(configuration: .ephemeral)

    /// Nil when the server is too old for it, or Jellyfin's address is unknown or has Quick Connect off.
    static func find(server: URL, known: URL?, device: JellyfinDevice) async -> QuickConnect? {
        struct Settings: Decodable { var jellyfinExternalHost: String? }
        guard let (data, _) = try? await call(server, "GET", "settings/public"),
              let settings = try? JSONDecoder().decode(Settings.self, from: data),
              let url = known ?? settings.jellyfinExternalHost.flatMap(URL.init(string:)), url.host() != nil else { return nil }
        let client = JellyfinClient(baseURL: url, device: device)
        guard let enabled: Bool = try? await client.get("QuickConnect/Enabled"), enabled else { return nil }
        return QuickConnect(server: server, jellyfin: client)
    }

    private struct State: Decodable {
        var Code: String
        var Secret: String
        var Authenticated: Bool
    }

    func start() async throws -> Code {
        let state: State = try await jellyfin.post("QuickConnect/Initiate")
        let base = jellyfin.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return Code(code: state.Code, secret: state.Secret, link: "\(base)/web/#/quickconnect?code=\(state.Code)")
    }

    /// Fails once the code has expired.
    func isApproved(_ code: Code) async throws -> Bool {
        let state: State = try await jellyfin.get("QuickConnect/Connect", query: ["secret": code.secret])
        return state.Authenticated
    }

    func signIn(_ code: Code) async throws -> TVAccount {
        struct Result: Decodable {
            struct User: Decodable { var Id: String }
            var AccessToken: String
            var User: User
        }
        let result: Result = try await jellyfin.post("Users/AuthenticateWithQuickConnect", json: ["Secret": code.secret])
        var client = jellyfin
        client.token = result.AccessToken
        client.userID = result.User.Id
        do {
            struct Pair: Decodable { var code: String, secret: String }
            let pair = try JSONDecoder().decode(Pair.self, from: try await Self.call(server, "POST", "auth/jellyfin/quickconnect/initiate", ["": ""]).0)
            _ = try await client.send("POST", "QuickConnect/Authorize", query: ["code": pair.code])
            let (_, response) = try await Self.call(server, "POST", "auth/jellyfin/quickconnect/authenticate", ["secret": pair.secret])
            let headers = response.allHeaderFields as? [String: String] ?? [:]
            guard let token = HTTPCookie.cookies(withResponseHeaderFields: headers, for: server).first(where: { $0.name == "connect.sid" })?.value
            else { throw APIError.unexpected }
            let profile = try await TipsarrAPI(serverURL: server, token: token).me()
            return TVAccount(serverURL: server, token: token, jellyfinURL: client.baseURL, jellyfinToken: result.AccessToken,
                             jellyfinUserID: result.User.Id, profile: profile)
        } catch {
            // No half-open session.
            await client.signOut()
            throw error
        }
    }

    /// Tipsarr offers Quick Connect in the part of its API that media players use.
    private static func call(_ server: URL, _ method: String, _ path: String, _ body: [String: String]? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: server.appending(path: "seerr/api/v1/" + path))
        request.httpMethod = method
        request.setValue(JellyfinClient.clientName, forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw APIError.unexpected }
        return (data, http)
    }
}
