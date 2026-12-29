import SwiftUI

struct SettingsScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(TVSession.self) private var session
    @State private var tipsarrVersion: String?
    @State private var jellyfinVersion: String?
    @State private var confirmSignOut = false

    var body: some View {
        HStack(alignment: .top, spacing: 120) {
            facts
            actions
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await loadVersions() }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 40) {
            if let context {
                Fact(title: "m.settings.account", value: context.profile.name)
                Fact(title: .verbatim("Tipsarr"), value: context.account.serverURL.absoluteString, detail: tipsarrVersion)
                Fact(title: .verbatim("Jellyfin"), value: context.account.jellyfinURL.absoluteString, detail: jellyfinVersion)
                Fact(title: "m.profile.version", value: TipsarrClient.appVersion)
            }
        }
        .frame(width: 700, alignment: .leading)
    }

    private var actions: some View {
        VStack(spacing: 24) {
            NavigationLink { HomeSettingsScreen() } label: { row("tv.settings.home") }
            Button { session.showProfiles() } label: { row("tv.settings.switch_profile") }
            NavigationLink { CloudScreen() } label: { row(.verbatim("iCloud")) }
            NavigationLink { AcknowledgementsScreen() } label: { row("tv.settings.acknowledgements") }
            Button(role: .destructive) { confirmSignOut = true } label: {
                Text("m.settings.sign_out").frame(maxWidth: .infinity)
            }
        }
        .frame(width: 700)
        .focusSection()
        .confirmationDialog(Text("m.settings.sign_out_confirm"), isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await session.signOut() } } label: { Text("m.settings.sign_out") }
            Button(role: .cancel) {} label: { Text("common.cancel") }
        }
    }

    private func row(_ title: LText) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: "chevron.forward").accessibilityHidden(true)
        }
    }

    private func loadVersions() async {
        guard let context else { return }
        struct Info: Decodable { var Version: String }
        async let tipsarr = try? context.api.status()
        async let jellyfin: Info? = try? context.jellyfin.get("System/Info/Public")
        tipsarrVersion = await tipsarr?.version
        jellyfinVersion = await jellyfin?.Version
    }
}

private struct Fact: View {
    var title: LText
    var value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}
