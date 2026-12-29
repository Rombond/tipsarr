import SwiftUI

/// "Who is watching?": the people signed in on this Apple TV, those of the person's other Apple TVs, and adding someone.
struct ProfilesScreen: View {
    @Environment(TVSession.self) private var session
    @FocusState private var focused: String?
    @State private var busy = false
    @State private var failure: String?
    @State private var removing: Entry?

    private struct Entry: Identifiable {
        var known: KnownProfile
        var account: TVAccount?
        var id: String { known.id }
    }

    private static let add = "add"

    private var entries: [Entry] {
        session.accounts.map { Entry(known: $0.known, account: $0) } + session.elsewhere.map { Entry(known: $0) }
    }

    var body: some View {
        VStack(spacing: 70) {
            Text("tv.profiles.title").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 60) {
                    ForEach(entries) { entry in
                        RoundTile(name: entry.known.name, detail: entry.account == nil ? L10n.string("tv.profiles.sign_in") : nil) {
                            open(entry)
                        } picture: {
                            ProfilePicture(profile: entry.known).opacity(entry.account == nil ? 0.5 : 1)
                        }
                        .focused($focused, equals: entry.id)
                        .contextMenu {
                            Button(role: .destructive) { removing = entry } label: { Label("tv.profiles.remove", systemImage: "trash") }
                        }
                    }
                    RoundTile(name: L10n.string("tv.profiles.add"), detail: nil) {
                        run { await session.addProfile() }
                    } picture: {
                        Tokens.palette.card.overlay { Image(systemName: "plus").font(.system(size: 60)).foregroundStyle(Tokens.palette.mutedFg) }
                    }
                    .focused($focused, equals: Self.add)
                }
                .padding(60)
                .containerRelativeFrame(.horizontal) { width, _ in max(width, CGFloat(entries.count + 1) * 270 + 60) }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            if busy { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($focused, session.last?.id ?? entries.first?.id ?? Self.add, priority: .userInitiated)
        .modifier(BackToLast())
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("common.dismiss", role: .cancel) {}
        }
        .confirmationDialog(Text(verbatim: L10n.string("tv.profiles.remove_confirm", removing?.known.name ?? "")),
                            isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { entry in
            Button(role: .destructive) { Task { await session.remove(entry.id) } } label: { Text("common.remove") }
            Button(role: .cancel) {} label: { Text("common.cancel") }
        }
    }

    private func open(_ entry: Entry) {
        if let account = entry.account { return session.activate(account) }
        run {
            do { try await session.signIn(as: entry.known) } catch { failure = APIError.from(error).localizedMessage }
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            await work()
            busy = false
        }
    }
}

/// Opened from the settings, Menu goes back to the profile in use.
private struct BackToLast: ViewModifier {
    @Environment(TVSession.self) private var session

    func body(content: Content) -> some View {
        if let last = session.last { content.onExitCommand { session.activate(last) } } else { content }
    }
}

/// The person's picture in Jellyfin, else their initial.
struct ProfilePicture: View {
    let profile: KnownProfile

    var body: some View {
        JellyfinImage(url: profile.jellyfinURL.appending(path: "UserImage").appending(queryItems: [URLQueryItem(name: "userId", value: profile.id)])) {
            Tokens.palette.card.overlay {
                Text(verbatim: profile.name.prefix(1).uppercased()).font(.system(size: 80, weight: .semibold)).foregroundStyle(Tokens.palette.mutedFg)
            }
        }
    }
}
