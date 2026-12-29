import SwiftUI

struct PersonScreen: View {
    let route: PersonRoute
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @State private var person: PersonDetail?
    @State private var error: APIError?
    @FocusState private var photoFocused: Bool
    @State private var focusPlaced = false

    var body: some View {
        Group {
            if let person {
                content(person)
            } else if let error {
                MessageView(symbol: "exclamationmark.triangle", title: .verbatim(error.localizedMessage)) {
                    Task { await load() }
                }
            } else {
                // Holds the focus: without any, Menu leaves the app instead of going back.
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).focusable()
            }
        }
        .background(Tokens.palette.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task { await load() }
    }

    private func load() async {
        guard person == nil, let context else { return }
        error = nil
        do {
            var loaded = try await context.api.person(id: route.id)
            // One poster per title, whatever the number of roles.
            var seen = Set<String>()
            loaded.credits = loaded.credits.filter { seen.insert($0.id).inserted }
            person = loaded
        } catch {
            if !Task.isCancelled { self.error = APIError.from(error) }
        }
    }

    private func content(_ person: PersonDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                header(person)
                // What can be watched now comes first.
                let owned = person.credits.filter(Self.isOwned)
                grid("tv.person.in_library", owned)
                grid(owned.isEmpty ? "m.person.known_for" : "tv.person.other_titles", person.credits.filter { !Self.isOwned($0) })
            }
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .defaultFocus($photoFocused, true, priority: .userInitiated)
        .task {
            // Only once: on the way back from a title the focus stays where it was.
            if !focusPlaced { photoFocused = true }
            focusPlaced = true
        }
    }

    private static func isOwned(_ item: MediaItem) -> Bool { item.state == .available || item.state == .partial }

    @ViewBuilder private func grid(_ title: LText, _ items: [MediaItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 32) {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                TileGrid(items: items) { item in
                    PosterTile(title: item.title, subtitle: item.releaseYear, state: RequestMarks.shared.state(of: item),
                               action: { openRoute(.media(item.route)) }) {
                        RemoteImage(path: item.posterPath, size: .w500) { PosterPlaceholder(title: item.title) }
                    }
                }
            }
        }
    }

    private func header(_ person: PersonDetail) -> some View {
        HStack(alignment: .top, spacing: 60) {
            RemoteImage(path: person.profilePath, size: .w500) {
                Tokens.palette.card.overlay { Image(systemName: "person.fill").font(.system(size: 90)).foregroundStyle(Tokens.palette.mutedFg) }
            }
            .frame(width: 280, height: 420)
            .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
            .accessibilityHidden(true)
            // Takes the focus on arrival without showing it: nothing looks selected.
            .focusable()
            .focused($photoFocused)
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: person.name).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(verbatim: facts(person)).font(.callout).foregroundStyle(Tokens.palette.mutedFg)
                if let biography = person.biography {
                    ExpandableText(title: person.name, text: biography, lines: 6)
                } else {
                    Text("person.no_bio").foregroundStyle(Tokens.palette.mutedFg)
                }
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }

    private func facts(_ person: PersonDetail) -> String {
        [person.department.flatMap { $0.isEmpty ? nil : L10n.department($0) },
         person.birthday.flatMap(TimeText.date).map { L10n.string("m.person.born", $0) },
         person.deathday.flatMap(TimeText.date).map { L10n.string("m.person.died", $0) }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
