import SwiftUI

/// Four wide tiles fill the safe width, as six posters do: the libraries, home videos.
enum LandscapeGrid {
    static let tileWidth: CGFloat = 392
    static let columns = 4
}

/// The person's Jellyfin libraries, in the order chosen in Jellyfin.
struct LibraryScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @State private var libraries: [JFLibrary]?
    @State private var failed = false

    var body: some View {
        Group {
            if let libraries, !libraries.isEmpty {
                ScrollView {
                    TileGrid(items: libraries, columns: LandscapeGrid.columns, rowSpacing: 56) { library in
                            LandscapeTile(title: library.name, width: LandscapeGrid.tileWidth) {
                                openRoute(.library(library))
                            } artwork: {
                                JellyfinImage(url: context?.jellyfin.imageURL(library, maxWidth: 800)) {
                                    Tokens.palette.card.overlay {
                                        Image(systemName: library.symbol).font(.system(size: 64)).foregroundStyle(Tokens.palette.mutedFg)
                                    }
                                }
                            }
                    }
                    .padding(.horizontal, TVLayout.edge)
                    .padding(.vertical, 40)
                }
                .ignoresSafeArea(edges: .horizontal)
            } else if failed {
                MessageView(symbol: "wifi.exclamationmark", title: "m.connect.unreachable", retry: retry)
            } else if libraries != nil {
                MessageView(symbol: "books.vertical", title: "tv.home.empty", message: "tv.home.empty_hint", retry: retry)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let jellyfin = context?.jellyfin else { return }
        do {
            libraries = try await jellyfin.libraries()
            failed = false
        } catch {
            if !Task.isCancelled { failed = libraries == nil }
        }
    }

    private func retry() {
        failed = false
        libraries = nil
        Task { await load() }
    }
}

/// The titles of one library, saga or folder.
struct LibraryContentScreen: View {
    @State private var model: LibraryModel
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(PlaybackCenter.self) private var playback

    init(library: JFLibrary) { _model = State(initialValue: LibraryModel(library: library)) }

    private struct LoadKey: Equatable {
        var options: LibraryOptions
        var finished: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: model.library.name).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if model.phase == .loaded {
                        Text(verbatim: L10n.string("library.count", model.total)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                LibraryControls(model: model)
                content
            }
            .padding(.horizontal, TVLayout.edge)
            .padding(.vertical, 24)
        }
        .ignoresSafeArea(edges: .horizontal)
        .background(Tokens.palette.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task(id: LoadKey(options: model.options, finished: playback.finishedCount)) {
            guard let jellyfin = context?.jellyfin else { return }
            await model.load(jellyfin)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 500)
        case .failed:
            MessageView(symbol: "wifi.exclamationmark", title: "m.connect.unreachable") {
                guard let jellyfin = context?.jellyfin else { return }
                Task { await model.load(jellyfin) }
            }
            .frame(minHeight: 500)
        case .loaded where model.items.isEmpty:
            MessageView(symbol: "books.vertical", title: "common.no_results").frame(minHeight: 500)
        case .loaded:
            grid
        }
    }

    private var grid: some View {
        TileGrid(items: model.items, columns: model.library.isWide ? LandscapeGrid.columns : 6) { item in
            tile(item).task {
                guard let jellyfin = context?.jellyfin else { return }
                await model.loadMore(jellyfin, after: item)
            }
        }
    }

    @ViewBuilder private func tile(_ item: JFItem) -> some View {
        let mark = item.isSaga || item.isFolder ? WatchMark.none : item.watchMark
        let open = { openRoute(TVRoute(item)) }
        if model.library.isWide {
            LandscapeTile(title: item.name, progress: item.progress, mark: mark, width: LandscapeGrid.tileWidth, action: open) {
                JellyfinImage(url: context?.jellyfin.imageURL(item, .primary, maxWidth: 800)) {
                    if item.isFolder {
                        Tokens.palette.card.overlay {
                            Image(systemName: "folder").font(.system(size: 64)).foregroundStyle(Tokens.palette.mutedFg)
                        }
                    } else {
                        PosterPlaceholder(title: item.name)
                    }
                }
            }
        } else {
            PosterTile(title: item.name, subtitle: item.productionYear.map(String.init), progress: item.progress,
                       mark: mark, action: open) {
                JellyfinImage(url: context?.jellyfin.posterURL(item)) { PosterPlaceholder(title: item.name) }
            }
        }
    }
}

/// Sort order, sagas and unwatched: one quiet row.
private struct LibraryControls: View {
    @Bindable var model: LibraryModel

    var body: some View {
        HStack(spacing: 24) {
            Menu {
                Picker(selection: $model.options.sortWithNaturalDirection) {
                    ForEach(JellyfinSort.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: { Text("library.sort_by") }
                Picker(selection: $model.options.descending) {
                    Text("library.ascending").tag(false)
                    Text("library.descending").tag(true)
                } label: { EmptyView() }
            } label: {
                Label { Text(model.options.sort.title) } icon: { Image(systemName: model.options.descending ? "arrow.down" : "arrow.up") }
                    .font(.callout)
            }
            .pickerStyle(.inline)
            if model.library.kind == .movies { toggle("tv.library.group_sagas", $model.options.groupSagas) }
            if model.library.kind != .sagas { toggle("tv.library.unwatched_only", $model.options.unwatchedOnly) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func toggle(_ title: LText, _ value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            Label { Text(title) } icon: { Image(systemName: value.wrappedValue ? "checkmark.circle.fill" : "circle") }
                .font(.callout)
        }
        .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
    }
}
