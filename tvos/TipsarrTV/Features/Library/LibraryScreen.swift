import SwiftUI

/// Six posters fill the safe width, edges aligned with the titles above them.
enum PosterGrid {
    static let columns = Array(repeating: GridItem(.fixed(TVLayout.posterWidth), spacing: 64), count: 6)
}

struct LibraryScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(PlaybackCenter.self) private var playback
    @State private var model = TVLibraryModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                LibraryControls(model: model)
                content
            }
            .padding(.horizontal, TVLayout.edge)
            .padding(.vertical, 24)
        }
        .ignoresSafeArea(edges: .horizontal)
        .task(id: model.filters) {
            guard let api = context?.api else { return }
            await model.reload(api)
        }
        .task {
            guard let api = context?.api else { return }
            await model.loadFacets(api)
        }
        .task(id: playback.finishedCount) {
            guard let api = context?.api else { return }
            await model.refreshWatched(api, finishedCount: playback.finishedCount)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 500)
        case .failed(let error):
            MessageView(symbol: "wifi.exclamationmark", title: .verbatim(error.localizedMessage), retry: retry)
                .frame(minHeight: 500)
        case .loaded where model.items.isEmpty:
            // Without a filter, an empty list means the library itself is empty.
            if model.filters == LibraryFilters(sort: model.filters.sort, descending: model.filters.descending) {
                MessageView(symbol: "books.vertical", title: "tv.home.empty", message: "tv.home.empty_hint", retry: retry)
                    .frame(minHeight: 500)
            } else {
                MessageView(symbol: "line.3.horizontal.decrease.circle", title: "common.no_results")
                    .frame(minHeight: 500)
            }
        case .loaded:
            grid
        }
    }

    private var grid: some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: 48) {
            ForEach(model.items) { item in
                PosterTile(title: item.title, subtitle: item.year.map(String.init), watched: item.watched) {
                    openRoute(.media(item.route))
                } artwork: {
                    if let path = item.tmdbPosterPath {
                        RemoteImage(path: path, size: .w500) { PosterPlaceholder(title: item.title) }
                    } else {
                        RemoteImage(serverPath: item.posterPath) { PosterPlaceholder(title: item.title) }
                    }
                }
                .task {
                    guard let api = context?.api else { return }
                    await model.loadMore(api, after: item)
                }
            }
        }
        .focusSection()
    }

    private func retry() {
        guard let api = context?.api else { return }
        Task { await model.reload(api, force: true) }
    }
}

/// Kind, genre, watched and sort order: one quiet row of menus.
private struct LibraryControls: View {
    @Bindable var model: TVLibraryModel

    var body: some View {
        HStack(spacing: 24) {
            menu(kindTitle, symbol: "rectangle.stack") {
                Picker(selection: $model.filters.kind) {
                    Text("library.all").tag(LibraryFilters.Kind.all)
                    Text("type.movies").tag(LibraryFilters.Kind.movie)
                    Text("type.shows").tag(LibraryFilters.Kind.tv)
                } label: { EmptyView() }
            }
            if !model.genres.isEmpty {
                menu(genre.wrappedValue.map { LText.verbatim($0) } ?? "m.library.genres_any", symbol: "theatermasks") {
                    Picker(selection: genre) {
                        Text("m.library.genres_any").tag(String?.none)
                        ForEach(model.genres) { Text(verbatim: $0.name).tag(String?.some($0.name)) }
                    } label: { EmptyView() }
                }
            }
            menu(watchedTitle(model.filters.watched), symbol: "eye") {
                Picker(selection: $model.filters.watched) {
                    ForEach(WatchedFilter.allCases, id: \.self) { Text(watchedTitle($0)).tag($0) }
                } label: { EmptyView() }
            }
            menu(model.filters.sort.title, symbol: "arrow.up.arrow.down") {
                Picker(selection: sort) {
                    ForEach(LibrarySort.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: { Text("library.sort_by") }
                Picker(selection: $model.filters.descending) {
                    Text("library.ascending").tag(false)
                    Text("library.descending").tag(true)
                } label: { EmptyView() }
            }
            Spacer()
            if model.phase == .loaded {
                Text(verbatim: L10n.string("library.count", model.total))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .focusSection()
    }

    private func menu(_ title: LText, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        Menu {
            content().pickerStyle(.inline)
        } label: {
            Label { Text(title) } icon: { Image(systemName: symbol) }
                .font(.callout)
        }
    }

    private var kindTitle: LText {
        switch model.filters.kind {
        case .all: "library.all"
        case .movie: "type.movies"
        case .tv: "type.shows"
        }
    }

    private func watchedTitle(_ filter: WatchedFilter) -> LText {
        switch filter {
        case .any: "tv.library.watched_any"
        case .yes: "library.watched"
        case .no: "m.library.unwatched"
        }
    }

    private var genre: Binding<String?> { $model.filters.singleGenre }

    /// Titles read best from A to Z, everything else from the highest or newest.
    private var sort: Binding<LibrarySort> { $model.filters.sortWithNaturalDirection }
}

private extension LibraryFilters {
    var singleGenre: String? {
        get { genres.first }
        set { genres = newValue.map { [$0] } ?? [] }
    }

    var sortWithNaturalDirection: LibrarySort {
        get { sort }
        set {
            sort = newValue
            descending = newValue != .title
        }
    }
}
