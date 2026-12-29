import SwiftUI

/// Shared frame of the sign-in steps: title, text, fields, one main button.
private struct SignInFrame<Fields: View>: View {
    var title: LText
    var subtitle: LText
    var error: String?
    @ViewBuilder var fields: Fields

    var body: some View {
        HStack(spacing: 120) {
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: "Tipsarr").font(.headline).foregroundStyle(Tokens.palette.mutedFg)
                Text(title).font(.title2.weight(.bold))
                Text(subtitle).foregroundStyle(Tokens.palette.mutedFg)
            }
            .frame(width: 640, alignment: .leading)
            VStack(alignment: .leading, spacing: 28) {
                fields
                if let error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .font(.callout).foregroundStyle(Tokens.palette.destructive)
                }
            }
            .frame(width: 760)
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ConnectScreen: View {
    @Environment(TVSession.self) private var session
    @AppStorage("lastServer") private var address = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        SignInFrame(title: "m.connect.title", subtitle: "m.connect.subtitle", error: error) {
            TextField(text: $address) { Text(verbatim: "tipsarr.example.com") }
                .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel(Text("m.connect.address"))
            Button { Task { await submit() } } label: {
                Text(choose(busy, "m.connect.checking", "m.connect.continue")).frame(maxWidth: .infinity)
            }
            .disabled(busy || address.isEmpty)
            Text("m.connect.footer").font(.caption).foregroundStyle(Tokens.palette.mutedFg)
        }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            try await session.connect(to: address)
        } catch {
            let failure = APIError.from(error)
            self.error = failure == .unreachable ? failure.localizedMessage : L10n.string("m.connect.not_tipsarr")
        }
    }
}

struct LoginScreen: View {
    let server: Server
    @Environment(TVSession.self) private var session
    @AppStorage("lastUsername") private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        SignInFrame(title: choose(session.expired, "m.session.expired_title", "login.title"),
                    subtitle: "m.login.subtitle", error: error) {
            TextField(text: $username) { Text("login.username") }
                .textContentType(.username).autocorrectionDisabled().textInputAutocapitalization(.never)
            SecureField(text: $password) { Text("login.password") }.textContentType(.password)
            Button { Task { await submit() } } label: {
                Text(choose(busy, "m.login.signing_in", "login.submit")).frame(maxWidth: .infinity)
            }
            .disabled(busy || username.isEmpty)
            Text(verbatim: server.host).font(.caption).foregroundStyle(Tokens.palette.mutedFg)
        }
        .onExitCommand { session.backToConnect() }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            try await session.signIn(server: server, username: username, password: password)
        } catch {
            self.error = APIError.from(error).localizedMessage
        }
    }
}

struct JellyfinAddressScreen: View {
    let server: Server
    let suggestion: String
    @Environment(TVSession.self) private var session
    @State private var address = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        SignInFrame(title: "tv.jellyfin.title", subtitle: "tv.jellyfin.subtitle", error: error) {
            TextField(text: $address) { Text(verbatim: "jellyfin.example.com") }
                .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button { Task { await submit() } } label: {
                Text(choose(busy, "m.connect.checking", "m.connect.continue")).frame(maxWidth: .infinity)
            }
            .disabled(busy || address.isEmpty)
        }
        .onAppear { address = suggestion }
        .onExitCommand { session.backToConnect() }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            try await session.useJellyfin(address: address, server: server)
        } catch JellyfinError.unauthorized {
            error = L10n.string("tv.jellyfin.refused")
        } catch {
            self.error = L10n.string("tv.jellyfin.not_jellyfin")
        }
    }
}

struct RoomScreen: View {
    @Environment(TVSession.self) private var session
    @State private var custom = ""

    var body: some View {
        SignInFrame(title: "tv.room.title", subtitle: "tv.room.subtitle") {
            ForEach(["tv.room.living", "tv.room.bedroom", "tv.room.office"], id: \.self) { key in
                let name = L10n.string(key)
                Button { session.setRoom(name) } label: { Text(verbatim: name).frame(maxWidth: .infinity) }
            }
            TextField(text: $custom) { Text("tv.room.other") }
                .onSubmit { session.setRoom(custom) }
        }
    }
}
