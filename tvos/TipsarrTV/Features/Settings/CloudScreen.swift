import SwiftUI

/// What iCloud holds, and sending or fetching it by hand.
struct CloudScreen: View {
    @Environment(TVSession.self) private var session
    @State private var stamp: SyncedStore.Stamp?
    @State private var profiles: [KnownProfile] = []
    @State private var home = (saved: false, same: false)
    @State private var busy = false
    @State private var result: LText?

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 24) {
                Text(verbatim: "iCloud").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("tv.cloud.hint").foregroundStyle(Tokens.palette.mutedFg)
            }
            .frame(width: 640, alignment: .leading)
            VStack(alignment: .leading, spacing: 32) {
                fact("tv.cloud.last", stamp.map { "\($0.device) · \($0.date.formatted(date: .abbreviated, time: .standard))" } ?? L10n.string("tv.cloud.nothing"))
                fact("tv.cloud.profiles", profiles.isEmpty ? L10n.string("tv.cloud.nothing") : profiles.map(\.name).joined(separator: ", "))
                fact("tv.settings.home", L10n.string(!home.saved ? "tv.cloud.nothing" : home.same ? "tv.cloud.same" : "tv.cloud.different"))
                VStack(spacing: 24) {
                    Button { send() } label: { Label("tv.cloud.send", systemImage: "icloud.and.arrow.up").frame(maxWidth: .infinity) }
                    Button { fetch() } label: { Label("tv.cloud.fetch", systemImage: "icloud.and.arrow.down").frame(maxWidth: .infinity) }
                }
                .padding(.top, 16)
                HStack(spacing: 20) {
                    if busy { ProgressView() }
                    if let result { Text(result).foregroundStyle(Tokens.palette.mutedFg) }
                }
                .frame(height: 60)
            }
            .frame(width: 860, alignment: .leading)
            .focusSection()
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar(.hidden, for: .tabBar)
        .onAppear(perform: read)
        .task { for await _ in SyncedStore.changes { read() } }
    }

    private func fact(_ title: LText, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.headline)
        }
        .accessibilityElement(children: .combine)
    }

    private func read() {
        stamp = SyncedStore.stamp
        profiles = SyncedStore.profiles()
        home = SyncedStore.homeState()
    }

    private func send() {
        result = SyncedStore.sendAll(session.accounts.map(\.known)) ? "tv.cloud.sent" : "tv.cloud.unavailable"
        read()
    }

    private func fetch() {
        guard !busy else { return }
        busy = true
        result = nil
        Task {
            result = await SyncedStore.fetchAll() ? "tv.cloud.fetched" : "tv.cloud.unavailable"
            busy = false
            read()
        }
    }
}
