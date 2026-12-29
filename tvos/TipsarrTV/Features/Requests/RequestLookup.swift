import Foundation

/// Finds the request of a title. The server has no such question, so every page of requests is read once and kept a minute.
@MainActor
final class RequestLookup {
    static let shared = RequestLookup()
    private var records: [RequestRecord] = []
    private var token: String?
    private var loadedAt = Date.distantPast

    func reset() { loadedAt = .distantPast }

    /// Newest first; empty when nobody (this person may see) asked for it.
    func requests(_ type: MediaType, _ tmdbId: Int, _ context: TVContext) async -> [RequestRecord] {
        if token != context.account.token || Date.now.timeIntervalSince(loadedAt) > 60 {
            var all: [RequestRecord] = []
            // 20 pages of 100: a stop for a server that never ends its list.
            for _ in 0..<20 {
                guard let page = try? await context.api.requests(.all, skip: all.count, take: 100) else { return [] }
                all += page.items
                if page.items.isEmpty || all.count >= page.total { break }
            }
            guard !Task.isCancelled else { return [] }
            records = all
            token = context.account.token
            loadedAt = .now
        }
        return records.filter { $0.type == type && $0.tmdbId == tmdbId }.sorted { $0.createdAt > $1.createdAt }
    }
}
