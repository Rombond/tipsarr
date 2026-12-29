import CoreImage.CIFilterBuiltins
import SwiftUI

/// Shared frame of the sign-in steps: title, text, fields, one main button.
private struct SignInFrame<Fields: View, Aside: View>: View {
    var title: LText
    var subtitle: LText
    var error: String?
    @ViewBuilder var fields: Fields
    /// Under the text, on the left.
    @ViewBuilder var aside: Aside

    var body: some View {
        HStack(spacing: 120) {
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: "Tipsarr").font(.headline).foregroundStyle(Tokens.palette.mutedFg)
                Text(title).font(.title2.weight(.bold))
                Text(subtitle).foregroundStyle(Tokens.palette.mutedFg)
                aside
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
        } aside: {}
        .modifier(BackToProfiles())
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
    let profile: KnownProfile?
    @Environment(TVSession.self) private var session
    @AppStorage("lastUsername") private var lastUsername = ""
    @State private var username = ""
    @State private var code: QuickConnect.Code?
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
        } aside: {
            if let code { QuickConnectCode(code: code) }
        }
        .onAppear { username = profile?.name ?? (session.accounts.isEmpty ? lastUsername : "") }
        .onExitCommand { if profile != nil { session.showProfiles() } else { session.backToConnect() } }
        .task { await quickConnect() }
    }

    /// Shows a code for as long as the screen is there; a new one when it expires.
    private func quickConnect() async {
        let jellyfin = profile?.jellyfinURL ?? session.jellyfinURL(for: server.url)
        guard let quick = await QuickConnect.find(server: server.url, known: jellyfin, device: session.device) else { return }
        while !Task.isCancelled {
            do {
                let started = try await quick.start()
                code = started
                while !(try await quick.isApproved(started)) { try await Task.sleep(for: .seconds(2)) }
                busy = true
                defer { busy = false }
                let account = try await quick.signIn(started)
                guard !Task.isCancelled else { return }
                return session.finish(account)
            } catch is CancellationError {
                return
            } catch let failure as APIError {
                error = failure.localizedMessage
            } catch {}
            code = nil
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            lastUsername = username
            try await session.signIn(server: server, username: username, password: password)
        } catch {
            self.error = APIError.from(error).localizedMessage
        }
    }
}

/// Back from the server address to the list of profiles; without any, Menu leaves the app as usual.
private struct BackToProfiles: ViewModifier {
    @Environment(TVSession.self) private var session

    func body(content: Content) -> some View {
        if session.hasProfiles { content.onExitCommand { session.leaveConnect() } } else { content }
    }
}

/// The code to approve in Jellyfin, and the same as a QR code for a phone.
private struct QuickConnectCode: View {
    let code: QuickConnect.Code

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("tv.quick.title").font(.headline)
            HStack(spacing: 32) {
                if let image = Self.qr(code.link) {
                    Image(uiImage: image).interpolation(.none).resizable()
                        .frame(width: 220, height: 220)
                        .padding(16)
                        .background(.white, in: .rect(cornerRadius: Tokens.Radius.lg))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: code.code).font(.system(size: 64, weight: .bold, design: .monospaced))
                        .accessibilityLabel(Text(verbatim: code.code.map(String.init).joined(separator: " ")))
                    Text("tv.quick.hint").font(.caption).foregroundStyle(Tokens.palette.mutedFg)
                }
            }
        }
        .padding(.top, 24)
    }

    private static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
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
        } aside: {}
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
