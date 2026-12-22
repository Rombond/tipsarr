import Foundation

/// What replaces the generic text. `title` nil keeps the push's; `poster` is a local file.
struct CompletedAlert: Sendable {
    var title: String?
    var body: String
    var poster: URL?
}

/// Reads what an alert is about from the server of the matching account.
struct AlertFetcher: Sendable {
    /// Per call. Someone away from a home-only server waits this long for the generic alert.
    private static let timeout: TimeInterval = 5

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = AlertFetcher.timeout
        configuration.timeoutIntervalForResource = AlertFetcher.timeout
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: SameServerRedirects(), delegateQueue: nil)
    }()

    /// nil when the alert must show as it came.
    func complete(event: String, id: String, server: String) async -> CompletedAlert? {
        defer { session.finishTasksAndInvalidate() }
        guard id.wholeMatch(of: /[A-Za-z0-9_\-]{1,64}/) != nil else { return nil }
        let text = AlertText(language: AlertLanguage.current)
        // The host named by the push only picks an account: the address called is always the one stored with its token.
        // Two people can share a phone and a server: the one who used it last first, the others when it may not see the item.
        let accounts = KeychainStore.all()
            .filter { Account.serverKey($0.serverURL) == server.lowercased() }
            .sorted { $0.lastUsed > $1.lastUsed }
        for account in accounts {
            do {
                if event.hasPrefix("request.") {
                    guard let data = try await get("api/v1/requests/\(id)", account: account) else { continue }
                    let request = try JSONDecoder().decode(RequestDetails.self, from: data)
                    return CompletedAlert(title: text.title(event), body: text.body(event, request),
                                          poster: await poster(request.posterPath, account: account))
                } else if event.hasPrefix("issue.") {
                    guard let data = try await get("api/v1/issues/\(id)", account: account) else { continue }
                    let issue = try JSONDecoder().decode(IssueDetails.self, from: data)
                    return CompletedAlert(title: text.title(event), body: text.body(event, issue),
                                          poster: await poster(issue.posterPath, account: account))
                }
                return nil
            } catch {
                return nil // unreachable or too slow: another account of the same server would wait again
            }
        }
        return nil
    }

    /// The poster in a temporary file (the system moves it), nil when there is none or it does not come in time.
    private func poster(_ path: String?, account: Account) async -> URL? {
        guard let name = path?.split(separator: "/").last, name.wholeMatch(of: /[A-Za-z0-9_\-]+\.(jpg|png)/) != nil,
              let data = try? await get("api/v1/images/tmdb/w500/\(name)", account: account) else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
        do { try data.write(to: file) } catch { return nil }
        return file
    }

    /// nil for any answer but 200; throws when the server does not answer.
    private func get(_ path: String, account: Account) async throws -> Data? {
        var request = URLRequest(url: account.serverURL.appending(path: path))
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        request.setValue(Locale.preferredLanguages.first ?? "en", forHTTPHeaderField: "X-Tipsarr-Language")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        request.setValue("ios/\(version)", forHTTPHeaderField: "X-Tipsarr-App")
        let (data, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
    }
}

/// The session token never follows a redirect to another server, nor back to plain HTTP.
private final class SameServerRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let from = response.url, to = request.url
        let sameHost = from?.host()?.lowercased() == to?.host()?.lowercased()
        let samePlace = from?.scheme == to?.scheme && from?.port == to?.port
        let upgrade = from?.scheme == "http" && to?.scheme == "https"
        completionHandler(sameHost && (samePlace || upgrade) ? request : nil)
    }
}
