import Foundation

/// A Jellyfin library, or something opened like one: a saga, a folder of home videos.
struct JFLibrary: Sendable, Hashable, Identifiable {
    enum Kind: Sendable { case movies, shows, sagas, home, saga, folder }

    var id: String
    var name: String
    var kind: Kind
    var imageTag: String?

    var isTopLevel: Bool { kind != .saga && kind != .folder }
    /// Home videos have stills, not posters.
    var isWide: Bool { kind == .home || kind == .folder }

    /// The kinds of titles its row of recent titles shows.
    var latestKinds: String {
        switch kind {
        case .movies: "Movie"
        case .shows: "Series"
        default: "Movie,Series,Video,MusicVideo"
        }
    }

    var symbol: String {
        switch kind {
        case .movies: "film"
        case .shows: "tv"
        case .sagas, .saga: "square.stack"
        case .home, .folder: "video"
        }
    }
}

extension JFItem {
    var isSaga: Bool { type == "BoxSet" }
    var isFolder: Bool { type == "Folder" || type == "PhotoAlbum" }
}

extension TVRoute {
    /// Where a Jellyfin title leads.
    init(_ item: JFItem) {
        if item.isSaga || item.isFolder {
            self = .library(JFLibrary(id: item.id, name: item.name, kind: item.isSaga ? .saga : .folder))
        } else if let tmdbId = item.tmdbId, item.isSeries || item.type == "Movie" {
            self = .media(MediaRoute(type: item.isSeries ? .tv : .movie, tmdbId: tmdbId, title: item.name))
        } else {
            self = .libraryItem(item)
        }
    }
}

extension JellyfinClient {
    /// The person's libraries with something to watch, in their Jellyfin order.
    func libraries() async throws -> [JFLibrary] {
        struct View: Decodable {
            var Id: String
            var Name: String
            var CollectionType: String?
            var ImageTags: [String: String]?
        }
        struct Views: Decodable { var Items: [View] }
        let views: Views = try await get("UserViews", query: ["userId": userID])
        return views.Items.compactMap { view in
            let kind: JFLibrary.Kind
            switch view.CollectionType {
            case "movies": kind = .movies
            case "tvshows": kind = .shows
            case "boxsets": kind = .sagas
            // A library without a type mixes everything.
            case "homevideos", "musicvideos", "unknown", nil: kind = .home
            // Music, books, photos, live TV, playlists.
            default: return nil
            }
            return JFLibrary(id: view.Id, name: view.Name, kind: kind, imageTag: view.ImageTags?["Primary"])
        }
    }

    func imageURL(_ library: JFLibrary, maxWidth: Int) -> URL? {
        library.imageTag.map { url("Items/\(library.id)/Images/Primary", ["tag": $0, "maxWidth": "\(maxWidth)", "quality": "90"]) }
    }

    func titles(in library: JFLibrary, _ options: LibraryOptions, start: Int, limit: Int) async throws -> JFItems {
        let sort = switch options.sort {
        case .added: library.kind == .shows ? "DateLastContentAdded" : "DateCreated"
        case .title: "SortName"
        case .year: "ProductionYear,PremiereDate"
        case .rating: "CommunityRating"
        case .runtime: "Runtime"
        }
        var query = [
            "userId": userID, "parentId": library.id, "startIndex": "\(start)", "limit": "\(limit)", "fields": "ProviderIds,RecursiveItemCount",
            "sortBy": options.sort == .title ? sort : "\(sort),SortName", "sortOrder": options.descending ? "Descending" : "Ascending",
        ]
        switch library.kind {
        case .movies:
            query["includeItemTypes"] = "Movie"
            query["recursive"] = "true"
            query["collapseBoxSetItems"] = options.groupSagas ? "true" : "false"
        case .shows:
            query["includeItemTypes"] = "Series"
            query["recursive"] = "true"
        case .sagas:
            query["includeItemTypes"] = "BoxSet"
            query["recursive"] = "true"
        case .saga:
            break
        case .home, .folder:
            // Folder by folder, as in Jellyfin; photos have no place here.
            query["excludeItemTypes"] = "Photo"
        }
        if options.unwatchedOnly { query["isPlayed"] = "false" }
        return try await get("Items", query: query)
    }
}
