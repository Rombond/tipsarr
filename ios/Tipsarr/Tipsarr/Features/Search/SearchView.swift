import SwiftUI

enum SearchScope: Hashable, CaseIterable {
    case all, movies, tv, people

    var title: LText {
        switch self {
        case .all: "search.tab_all"
        case .movies: "type.movies"
        case .tv: "type.shows"
        case .people: "type.people"
        }
    }
}

struct SearchView: View {
    /// The unfolded Duo in landscape: the landing page splits into two columns.
    @Environment(\.duoUnfolded) private var duo
    @Environment(\.appContext) private var context
    @State private var model: SearchModel
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var filters = SearchFilters()
    @State private var showFilters = false

    init(api: TipsarrAPI) {
        _model = State(initialValue: SearchModel(api: api))
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        stackBody
        .sheet(isPresented: $showFilters) {
            SearchFiltersSheet(filters: $filters, genres: model.genres, years: resultYears, canSearchAdult: canSearchAdult)
                .tipsarrSheet(detents: [.large])
                .task { await model.loadGenres() }
        }
        .task(id: SearchKey(query: query, adult: includeAdult)) {
            // Debounce: typing cancels this task before the request starts.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await model.search(query, adult: includeAdult)
        }
    }

    private struct SearchKey: Hashable { var query: String; var adult: Bool }

    private var canSearchAdult: Bool { context?.profile.can(.searchAdult) ?? false }
    /// Adult titles only with the permission (the server ignores the flag without it anyway).
    private var includeAdult: Bool { filters.includeAdult && canSearchAdult }

    private var stackBody: some View {
        NavigationStack {
            searchable(pane, placement: .navigationBarDrawer(displayMode: .always))
                .mediaDestinations()
        }
    }

    private var pane: some View {
        Group {
            if trimmed.isEmpty { landing } else { results }
        }
        .background(Tokens.palette.bg)
        .navigationTitle("m.tab.search")
        // Inline elsewhere: switching between large and inline titles left a stale large-title offset (a gap under the search field) when a search started from the recents.
        .duoTitle(.inline, clearsScrolledBar: false)
        // The scopes are our own segmented control so the filter button can sit next to it.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !trimmed.isEmpty { scopeBar }
        }
    }

    private var scopeBar: some View {
        HStack(spacing: Tokens.Spacing.md) {
            Picker("m.tab.search", selection: $scope) {
                ForEach(SearchScope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if showsFilters { filtersButton }
        }
        .padding(.horizontal, Tokens.Spacing.lg)
        .padding(.vertical, Tokens.Spacing.xs)
    }

    private var showsFilters: Bool { !trimmed.isEmpty && scope != .people }

    /// Same glass circle as the system "Fermer" button of the search field.
    private var filtersButton: some View {
        Button { showFilters = true } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.title3.weight(.medium))
                .foregroundStyle(filters.activeCount == 0 ? Tokens.palette.fg : Color.white)
                .frame(width: Tokens.Size.touchTarget, height: Tokens.Size.touchTarget)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(filters.activeCount == 0 ? .regular.interactive() : .regular.tint(.accentColor).interactive(), in: .circle)
        .accessibilityLabel(Text("m.search.filters"))
        .accessibilityValue(Text(verbatim: filters.activeCount == 0 ? "" : String(filters.activeCount)))
    }

    /// Years of the loaded titles, for the year menus of the filter sheet.
    private var resultYears: ClosedRange<Int>? {
        let years = model.items.compactMap { $0.releaseYear.flatMap { Int($0) } }
        guard let low = years.min(), let high = years.max() else { return nil }
        return low...high
    }

    private func searchable<V: View>(_ view: V, placement: SearchFieldPlacement) -> some View {
        view
            .searchable(text: $query, placement: placement, prompt: Text("m.search.prompt"))
            .onSubmit(of: .search) { model.remember(query) }
    }

    // MARK: Landing (no query)

    /// Only the recent searches are a List (swipe to delete); the genre chips stay outside it, because inside a List row one tap fires every chip link.
    private var landing: some View {
        ScrollView {
            Group { if duo, !model.recents.isEmpty {
                // The unfolded Duo is wide but short: recents on the left, genres on the right, both in sight.
                HStack(alignment: .top, spacing: 0) {
                    recentsList
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    genres
                        .padding(.horizontal, Tokens.Spacing.lg)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if !model.recents.isEmpty { recentsList }
                    genres
                        .padding(.horizontal, Tokens.Spacing.lg)
                        .padding(.top, Tokens.Spacing._2xl)
                }
            } }
            // Without the recents nothing fills the width, and the chips would sit centred instead of at the edge.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await model.loadGenres() }
    }

    private var recentsList: some View {
        let insets = EdgeInsets(top: 0, leading: Tokens.Spacing.lg, bottom: 0, trailing: Tokens.Spacing.lg)
        return List {
            HStack {
                Text("m.search.recents").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("m.search.clear") { model.clearRecents() }.font(.subheadline)
            }
            .frame(minHeight: Tokens.Size.touchTarget)
            .listRowInsets(insets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            ForEach(model.recents, id: \.self) { recent in
                Button { query = recent } label: {
                    Label { Text(verbatim: recent).lineLimit(1) } icon: { Image(systemName: "clock.arrow.circlepath") }
                        .frame(maxWidth: .infinity, minHeight: Tokens.Size.touchTarget, maxHeight: Tokens.Size.touchTarget, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.palette.fg)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) { model.removeRecent(recent) } label: { Image(systemName: "trash") }
                        .accessibilityLabel(Text("m.search.clear"))
                }
                .listRowInsets(insets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .listRowSpacing(0)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        // The list sits in the page's scroll view, so it takes the height of its rows: the header and each row are one touch target tall.
        .frame(height: CGFloat(model.recents.count + 1) * Tokens.Size.touchTarget)
    }

    @ViewBuilder private var genres: some View {
        if !model.genres.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.lg) {
                Text("m.search.genres").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: Tokens.Spacing.sm) {
                    ForEach(model.genres) { genre in
                        NavigationLink(value: genre.route) {
                            Text(verbatim: genre.name)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, Tokens.Spacing.md)
                                .frame(minHeight: Tokens.Size.touchTarget - Tokens.Spacing.sm)
                                .background(Tokens.palette.muted, in: .capsule)
                                .foregroundStyle(Tokens.palette.fg)
                        }
                    }
                }
            }
        }
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        switch model.phase {
        case .idle, .loading:
            ScrollView {
                LazyVGrid(columns: Self.columns, spacing: Tokens.Spacing.lg) {
                    ForEach(0..<9, id: \.self) { _ in PosterSkeleton() }
                }
                .padding(Tokens.Spacing.lg)
            }
        case .failed(let error):
            ErrorState(error: error) { await model.search(query, adult: includeAdult) }
        case .loaded:
            let titles = visibleTitles
            if !hasResults && filters.activeCount > 0 && !model.items.isEmpty {
                StateView.noResults()
            } else if !hasResults {
                StateView(symbol: "magnifyingglass",
                          title: LText.verbatim(L10n.string("search.nothing", trimmed)),
                          message: "search.nothing_hint")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                        if scope == .all || scope == .people { peopleSection }
                        if scope != .people { titlesGrid(titles) }
                    }
                    .padding(.vertical, Tokens.Spacing.sm)
                }
            }
        }
    }

    private var hasResults: Bool {
        switch scope {
        case .all: !visibleTitles.isEmpty || !model.people.isEmpty
        case .people: !model.people.isEmpty
        case .movies, .tv: !visibleTitles.isEmpty
        }
    }

    private var visibleTitles: [MediaItem] {
        let titles = switch scope {
        case .all: model.items
        case .movies: model.items.filter { $0.type == .movie }
        case .tv: model.items.filter { $0.type == .tv }
        case .people: [MediaItem]()
        }
        return filters.apply(to: titles, genreList: model.genres)
    }

    @ViewBuilder private var peopleSection: some View {
        if !model.people.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
                Text("type.people").font(.title3.weight(.semibold)).padding(.horizontal, Tokens.Spacing.lg)
                    .accessibilityAddTraits(.isHeader)
                if scope == .people {
                    VStack(spacing: 0) {
                        ForEach(model.people) { person in
                            NavigationLink(value: person.route) { PersonRow(person: person) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Tokens.Spacing.lg)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Tokens.Spacing.md) {
                            ForEach(model.people.prefix(12)) { person in
                                NavigationLink(value: person.route) { PersonBubble(person: person) }.buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Tokens.Spacing.lg)
                    }
                }
            }
        }
    }

    private func titlesGrid(_ titles: [MediaItem]) -> some View {
        LazyVGrid(columns: Self.columns, spacing: Tokens.Spacing.lg) {
            ForEach(titles) { item in
                MediaLink(route: item.route, requestable: item.state == nil) {
                    PosterCard(item: item)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { model.remember(query) })
                .task { await model.loadMore(after: item) }
            }
        }
        .padding(.horizontal, Tokens.Spacing.lg)
    }

    private static let columns = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: Tokens.Spacing.md, alignment: .top)]
}

struct PersonBubble: View {
    let person: PersonSummary

    var body: some View {
        VStack(spacing: Tokens.Spacing.xs) {
            PersonPhoto(path: person.profilePath).frame(width: 72, height: 72)
            Text(verbatim: person.name).font(.caption.weight(.medium)).lineLimit(1)
            if let department = person.department, !department.isEmpty {
                Text(verbatim: L10n.department(department)).font(.caption2).foregroundStyle(Tokens.palette.mutedFg).lineLimit(1)
            }
        }
        .frame(width: 88)
        .accessibilityElement(children: .combine)
    }
}

struct PersonRow: View {
    let person: PersonSummary

    var body: some View {
        HStack(spacing: Tokens.Spacing.md) {
            PersonPhoto(path: person.profilePath).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: person.name).font(.body.weight(.medium))
                if let department = person.department, !department.isEmpty {
                    Text(verbatim: L10n.department(department)).font(.footnote).foregroundStyle(Tokens.palette.mutedFg)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Tokens.palette.mutedFg)
        }
        .frame(minHeight: Tokens.Size.touchTarget + Tokens.Spacing.md)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct PersonPhoto: View {
    let path: String?

    var body: some View {
        RemoteImage(path: path, size: .w185) {
            Image(systemName: "person.fill").foregroundStyle(Tokens.palette.mutedFg)
        }
        .background(Tokens.palette.muted)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Navigation values every stack that shows titles must handle.
    func mediaDestinations() -> some View {
        navigationDestination(for: MediaRoute.self) { MediaDetailScreen(route: $0) }
            .navigationDestination(for: PersonRoute.self) { PersonScreen(route: $0) }
            .navigationDestination(for: GenreRoute.self) { GenreScreen(route: $0) }
            .navigationDestination(for: CollectionRoute.self) { CollectionScreen(route: $0) }
    }
}
