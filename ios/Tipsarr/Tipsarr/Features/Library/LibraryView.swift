import SwiftUI

struct LibraryView: View {
    /// Width of the screen: a half-width pane of an iPad or Duo window is as narrow as a phone, whatever the size class says.
    @State private var width: CGFloat = 0
    private var roomy: Bool { width >= 600 }
    @State private var model: LibraryModel
    @State private var showFilters = false
    @AppStorage("libraryLayout") private var listLayout = false
    @Binding var path: NavigationPath
    /// The Duo's right pane: while a title is open there, its own bar holds the trailing buttons. The unfolded
    /// Duo draws one column of bar items under the status icons and drops them all when both bars fill it.
    @Environment(\.detailPane) private var pane
    private var paneOpen: Bool { pane?.content != nil }

    init(api: TipsarrAPI, path: Binding<NavigationPath>) {
        _model = State(initialValue: LibraryModel(api: api))
        _path = path
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.lg) {
                    chips
                    content
                }
                .padding(.vertical, Tokens.Spacing.sm)
            }
            .paneScroll(id: { route in model.items.first { $0.route == route }?.id })
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
            .background(Tokens.palette.bg)
            .navigationTitle("library.title")
            .duoTitle()
            // No search field: the Search tab is always one tap away.
            .toolbar {
                if !paneOpen { ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { listLayout.toggle() } label: {
                        Image(systemName: listLayout ? "square.grid.2x2" : "list.bullet")
                    }
                    .accessibilityLabel(Text(choose(listLayout, "m.library.grid", "m.library.list")))
                    Button { showFilters = true } label: {
                        Image(systemName: model.filters.sheetIsDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel(Text("library.filters"))
                } }
            }
            .task(id: model.filters) {
                // Typing in the search field changes `filters`: wait a moment so only the last text is sent.
                if !model.filters.query.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled else { return }
                await model.reload()
            }
            .task { await model.loadFacets() }
            .refreshable { await model.reload(force: true) }
            .mediaDestinations()
            .sheet(isPresented: $showFilters) {
                LibraryFiltersSheet(filters: $model.filters, facets: model.facets)
                    .tipsarrSheet(detents: [.large])
            }
        }
    }

    // MARK: Chips

    private var chips: some View {
        HStack(spacing: Tokens.Spacing.md) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.Spacing.sm) {
                    Chip(title: "library.all", isSelected: model.filters.kind == .all && model.filters.watched != .no) {
                        model.filters.kind = .all
                        model.filters.watched = .any
                    }
                    Chip(title: "type.movies", isSelected: model.filters.kind == .movie) { model.filters.kind = .movie }
                    Chip(title: "type.shows", isSelected: model.filters.kind == .tv) { model.filters.kind = .tv }
                    Chip(title: "m.library.unwatched", isSelected: model.filters.watched == .no) {
                        model.filters.watched = model.filters.watched == .no ? .any : .no
                    }
                }
                .padding(.leading, Tokens.Spacing.lg)
            }
            // Wide screens have room for the count and the sort order, as in Penpot.
            if roomy, model.phase == .loaded {
                Text(verbatim: L10n.string("library.count", String(model.total)) + " · " + model.filters.sort.title.resolved)
                    .font(.footnote)
                    .foregroundStyle(Tokens.palette.mutedFg)
                    .lineLimit(1)
                    .padding(.trailing, Tokens.Spacing.lg)
            }
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            LazyVGrid(columns: columns, spacing: Tokens.Spacing.lg) {
                ForEach(0..<9, id: \.self) { _ in PosterSkeleton() }
            }
            .padding(.horizontal, Tokens.Spacing.lg)
        case .failed(let error):
            ErrorState(error: error) { await model.reload() }
        case .loaded where model.neverSynced:
            StateView(symbol: "books.vertical", title: "library.title", message: "library.empty").frame(minHeight: 360)
        case .loaded where model.items.isEmpty:
            StateView.noResults().frame(minHeight: 360)
        case .loaded:
            if listLayout { list } else { grid }
            if model.loadingMore { ProgressView().frame(maxWidth: .infinity).padding() }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: Tokens.Spacing.lg) {
            ForEach(model.items) { item in
                MediaLink(route: item.route) {
                    PosterCard(title: item.title, subtitle: item.year.map(String.init), posterPath: item.tmdbPosterPath,
                               serverPosterPath: item.tmdbPosterPath == nil ? item.posterPath : nil, watched: item.watched, kind: item.type,
                               rating: RatingInput(type: item.type, tmdbId: item.tmdbId, tmdb: item.rating))
                }
                .buttonStyle(.plain)
                .task { await model.loadMore(after: item) }
            }
        }
        .padding(.horizontal, Tokens.Spacing.lg)
    }

    private var list: some View {
        LazyVStack(spacing: 0) {
            ForEach(model.items) { item in
                MediaLink(route: item.route) { LibraryRow(item: item) }
                    .buttonStyle(.plain)
                    .task { await model.loadMore(after: item) }
                Divider()
            }
        }
        .padding(.horizontal, Tokens.Spacing.lg)
    }

    /// Phone: 3 columns. Wide pages get bigger posters (about 6 columns on an iPad in landscape, as in Penpot) instead of
    /// a dozen thumbnails.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: roomy ? 150 : 104, maximum: roomy ? 220 : 180), spacing: Tokens.Spacing.md, alignment: .top)]
    }
}

private struct LibraryRow: View {
    let item: LibraryItem

    var body: some View {
        HStack(spacing: Tokens.Spacing.md) {
            Group {
                if let path = item.tmdbPosterPath {
                    RemoteImage(path: path, size: .w185) { Image(systemName: "film").foregroundStyle(Tokens.palette.mutedFg) }
                } else {
                    RemoteImage(serverPath: item.posterPath) { Image(systemName: "film").foregroundStyle(Tokens.palette.mutedFg) }
                }
            }
            .frame(width: 56, height: 84)
            .background(Tokens.palette.muted)
            .clipShape(.rect(cornerRadius: Tokens.Radius.sm))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                Text(verbatim: item.title).font(.body.weight(.semibold)).lineLimit(2)
                Text(verbatim: meta).font(.footnote).foregroundStyle(Tokens.palette.mutedFg).lineLimit(1)
                if item.watched {
                    Label { Text("library.watched_state") } icon: { Image(systemName: "eye.fill") }
                        .font(.caption)
                        .foregroundStyle(Tokens.palette.mutedFg)
                }
            }
            Spacer(minLength: 0)
            RatingLabel(input: RatingInput(type: item.type, tmdbId: item.tmdbId, tmdb: item.rating))
        }
        .padding(.vertical, Tokens.Spacing.sm)
        .frame(minHeight: Tokens.Size.touchTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var meta: String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let minutes = item.runtimeMinutes, minutes > 0 {
            parts.append(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
        }
        if !item.genres.isEmpty { parts.append(item.genres.prefix(2).formatted()) }
        return parts.joined(separator: " · ")
    }
}
