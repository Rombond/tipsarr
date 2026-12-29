import SwiftUI

/// The whole TMDB catalogue; before typing, what is trending.
struct SearchScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @State private var model = TVSearchModel()
    @State private var query = ""
    @State private var kind = Kind.all
    @State private var ownedOnly = false

    private enum Kind: CaseIterable {
        case all, movies, shows, people
        var title: LText {
            switch self {
            case .all: "library.all"
            case .movies: "type.movies"
            case .shows: "type.shows"
            case .people: "type.people"
            }
        }
    }

    private struct FilterKey: Equatable {
        var kind: Kind
        var ownedOnly: Bool
        var query: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                filters
                content
            }
            .padding(.vertical, 24)
        }
        .ignoresSafeArea(edges: .horizontal)
        .searchable(text: $query, prompt: Text("m.search.prompt"))
        .task(id: query) {
            guard let api = context?.api else { return }
            await model.search(api, query)
        }
        // A filter can leave little of what is loaded: read on until the screen is full.
        .task(id: FilterKey(kind: kind, ownedOnly: ownedOnly, query: model.shownQuery)) {
            guard let api = context?.api, kind != .people, kind != .all || ownedOnly else { return }
            await model.fill(api, matching: matches)
        }
        #if DEBUG
        .onAppear { if let text = DebugLaunch.query { query = text } }
        #endif
    }

    private var filters: some View {
        HStack(spacing: 24) {
            ForEach(Kind.allCases, id: \.self) { item in
                choice(item.title, selected: kind == item) { kind = item }
            }
            if kind != .people { choice("tv.person.in_library", selected: ownedOnly) { ownedOnly.toggle() } }
        }
        .padding(.horizontal, TVLayout.edge)
        .focusSection()
    }

    private func choice(_ title: LText, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { Image(systemName: selected ? "checkmark.circle.fill" : "circle") }.font(.callout)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var titlesShown: [MediaItem] { model.items.filter(matches) }
    private var peopleShown: [PersonSummary] { ownedOnly || kind == .movies || kind == .shows ? [] : model.people }

    private func matches(_ item: MediaItem) -> Bool {
        let rightKind = switch kind {
        case .all: true
        case .movies: item.type == .movie
        case .shows: item.type == .tv
        case .people: false
        }
        return rightKind && (!ownedOnly || item.state == .available || item.state == .partial)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 400)
        case .failed(let error):
            MessageView(symbol: "wifi.exclamationmark", title: .verbatim(error.localizedMessage), retry: retry)
                .frame(minHeight: 400)
        case .loaded where titlesShown.isEmpty && peopleShown.isEmpty && model.filling:
            ProgressView().frame(maxWidth: .infinity, minHeight: 400)
        case .loaded where titlesShown.isEmpty && peopleShown.isEmpty:
            MessageView(symbol: "magnifyingglass",
                        title: .verbatim(model.shownQuery.isEmpty
                            ? L10n.string("common.no_results") : L10n.string("search.nothing", model.shownQuery)),
                        message: model.shownQuery.isEmpty ? nil : "search.nothing_hint")
                .frame(minHeight: 400)
        case .loaded:
            VStack(alignment: .leading, spacing: 32) {
                if !titlesShown.isEmpty { titles }
                if !peopleShown.isEmpty { people }
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 32) {
            if model.shownQuery.isEmpty {
                Text("discover.trending").font(.title3.weight(.semibold))
            }
            LazyVGrid(columns: PosterGrid.columns, spacing: 48) {
                ForEach(titlesShown) { item in
                    PosterTile(title: item.title, subtitle: subtitle(item), state: RequestMarks.shared.state(of: item)) {
                        openRoute(.media(item.route))
                    } artwork: {
                        RemoteImage(path: item.posterPath, size: .w500) { PosterPlaceholder(title: item.title) }
                    }
                    .task {
                        guard let api = context?.api else { return }
                        await model.loadMore(api, after: item)
                    }
                }
            }
        }
        .padding(.horizontal, TVLayout.edge)
        .focusSection()
    }

    private var people: some View {
        Rail(title: "type.people", items: peopleShown) { PersonTile(person: $0) }
    }

    /// The state is written as well as badged: the library's titles must be easy to tell apart.
    private func subtitle(_ item: MediaItem) -> String? {
        let parts = [item.releaseYear, item.state?.title.resolved].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func retry() {
        guard let api = context?.api else { return }
        Task { await model.search(api, query, force: true) }
    }
}

private struct PersonTile: View {
    let person: PersonSummary
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        Button {
            openRoute(.person(person.route))
        } label: {
            RemoteImage(path: person.profilePath, size: .w185) {
                Tokens.palette.card.overlay {
                    Image(systemName: "person.fill").font(.title).foregroundStyle(Tokens.palette.mutedFg)
                }
            }
            .frame(width: 180, height: 180)
            .clipShape(.circle)
            .hoverEffect(.highlight)
            Text(verbatim: person.name).font(.caption).lineLimit(1).frame(width: 220)
        }
        .buttonStyle(.borderless)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Text(verbatim: person.name))
    }
}
