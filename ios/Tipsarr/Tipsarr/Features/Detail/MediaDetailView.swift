import SwiftUI

/// Entry point used by every `NavigationLink(value: MediaRoute)`.
struct MediaDetailScreen: View {
    let route: MediaRoute
    @Environment(\.appContext) private var context
    @Environment(\.mediaShown) private var mediaShown

    var body: some View {
        if let context {
            MediaDetailView(route: route, context: context)
                .id(route)
                .onAppear { mediaShown?(route) }
                .onDisappear { mediaShown?(nil) }
        }
    }
}

struct MediaDetailView: View {
    /// Widest the text column gets (padding included); wider pages centre it.
    static let columnWidth: CGFloat = 720

    @State private var model: MediaDetailModel
    private let serverURL: URL
    @State private var sheet: Sheet?
    /// Width of the page: the detail can fill a phone, an iPad screen, a split view column or a Duo pane.
    @State private var width: CGFloat = 0
    /// The bar column on the right of the unfolded Duo (status icons, toolbar), measured by the pane's shell:
    /// the banner runs under it, the text and buttons stay clear of it. Zero everywhere else.
    @Environment(\.paneTrailingInset) private var trailingInset
    /// Where the column's text starts; horizontal rows start there too but scroll to the edges of the page.
    private var columnInset: CGFloat { max(0, (width - Self.columnWidth) / 2) + Tokens.Spacing.lg }
    @State private var confirmCancel = false
    @Environment(ToastCenter.self) private var toast
    @Environment(\.liveUpdates) private var live
    @Environment(\.appContext) private var context
    /// Set when the page is the Duo's right pane: close and expand join the share button.
    @Environment(\.paneHost) private var paneHost

    enum Sheet: Identifiable {
        case request, report
        var id: Self { self }
    }

    init(route: MediaRoute, context: AppContext) {
        _model = State(initialValue: MediaDetailModel(route: route, context: context))
        serverURL = context.api.serverURL
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                DetailSkeleton(title: model.route.title)
            case .failed(let error):
                ErrorState(error: error) { await model.load() }
                    .frame(maxHeight: .infinity)
            case .loaded:
                if let detail = model.detail { content(detail) }
            }
        }
        .background(Tokens.palette.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar {
            if let link = DeepLink.mediaURL(server: serverURL, type: model.route.type, tmdbId: model.route.tmdbId) {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: link, subject: Text(verbatim: shareTitle), message: Text(verbatim: shareMessage)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(Text("m.detail.share"))
                }
            }
            if let paneHost {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { paneHost.expanded.toggle() } label: {
                        Image(systemName: paneHost.expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityLabel(Text(paneHost.expanded ? "m.detail.collapse" : "m.detail.expand"))
                    Button { paneHost.content = nil; paneHost.expanded = false } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("m.detail.close"))
                }
            }
        }
        .task { await model.load() }
        .onChange(of: live?.requestsTick) { Task { await model.load() } }
        // iOS 26 floats a sheet that is not full height above the bottom edge: darken the page so its text does not
        // show in the gap under the request sheet. The system dim alone leaves that text readable in the thin gap, so the
        // lower half fades to opaque black (the sheet covers most of it).
        .overlay {
            ZStack {
                Color.black.opacity(0.45)
                LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)
            }
                .opacity(sheet == nil ? 0 : 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.25), value: sheet == nil)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .request:
                RequestSheet(model: model) { record in
                    self.sheet = nil
                    announce(record)
                }
                .tipsarrSheet(detents: nil)
            case .report:
                ReportIssueSheet(title: model.route.title) { kind, message in
                    try await model.report(kind: kind, message: message)
                    self.sheet = nil
                    toast.show(L10n.string("issue.toast_reported"))
                }
                .tipsarrSheet(detents: [.medium, .large])
            }
        }
    }

    // MARK: Share

    private var shareTitle: String { model.detail?.title ?? model.route.title }

    /// Title with year, and the web page as a fallback for people without the app.
    private var shareMessage: String {
        let title = [shareTitle, model.detail?.year.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        let web = serverURL.appending(path: "media/\(model.route.type.rawValue)/\(model.route.tmdbId)")
        return "\(title)\n\(web.absoluteString)"
    }

    // MARK: Content

    private func content(_ detail: MediaDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                DetailHeader(detail: detail, badge: model.badge, width: width)
                    .padding(.bottom, -Tokens.Spacing.sm)
                Group {
                    RatingsStrip(ratings: model.ratings, link: .init(type: detail.type, tmdbId: detail.tmdbId, title: detail.title, imdbId: detail.imdbId))
                    actionRow(detail)
                    banners
                    overview(detail)
                    if let id = detail.collectionId, id != 0 { collectionBanner(detail, id: id) }
                    if detail.type == .tv, !model.regularSeasons.isEmpty { seasons }
                    facts(detail)
                }
                .modifier(DetailColumn())
                .safeAreaPadding(.trailing, trailingInset)
                // The horizontal rows run the whole width of the page; their first card lines up with the column.
                Group {
                    if !detail.cast.isEmpty { cast(detail) }
                    if !detail.recommendations.isEmpty { recommendations(detail) }
                    if model.canReport { reportRow.modifier(DetailColumn()) }
                }
                .safeAreaPadding(.trailing, trailingInset)
            }
            .padding(.bottom, Tokens.Spacing._3xl)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .ignoresSafeArea(edges: trailingInset > 0 ? [.top, .trailing] : .top)
        // No blur over the banner under the status bar.
        .scrollEdgeEffectHidden(true, for: .top)
        .refreshable { await model.load() }
    }

    // MARK: Actions

    private func actionRow(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            HStack(spacing: Tokens.Spacing.md) {
                mainButton
                trailerButton(detail)
                menu(detail)
            }
            if case .inProgress(.downloading, _) = model.action, let request = model.request, let percent = live?.progress[request.id]?.percent ?? request.progressPercent {
                ProgressBar(percent: percent)
                HStack {
                    Text(verbatim: L10n.string("req.stage.downloading_pct", percent))
                    if let eta = live?.progress[request.id]?.etaSeconds ?? request.etaSeconds, eta > 0 {
                        Text(Duration.seconds(eta), format: .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
                    }
                }
                .font(.footnote)
                .foregroundStyle(Tokens.palette.mutedFg)
            }
        }
            .confirmationDialog(
                Text(verbatim: L10n.string("m.request.cancel_confirm", model.route.title)),
                isPresented: $confirmCancel, titleVisibility: .visible
            ) {
                Button("m.request.cancel", role: .destructive) { Task { await run { try await model.cancelRequest() } } }
                Button("m.request.keep", role: .cancel) {}
            }
    }

    @ViewBuilder private var mainButton: some View {
        switch model.action {
        case .request:
            if model.mayRequest {
                Button { Task { await startRequest() } } label: {
                    Label { Text(choose(model.busy, "media.requesting", "media.request")) } icon: { Image(systemName: "plus") }
                }
                .buttonStyle(.tipsarr(.primary, fullWidth: true, capsule: true))
                .disabled(model.busy)
            }
        case .inProgress(let state, let cancellable):
            Button { if cancellable { confirmCancel = true } } label: {
                Label { Text(state.title) } icon: { Image(systemName: state.symbol) }
            }
            .buttonStyle(.tipsarr(.secondary, fullWidth: true, capsule: true))
            .disabled(!cancellable)
        case .available(let url):
            if let url {
                Button { openInJellyfin(web: url) } label: {
                    Label { Text("m.detail.open_jellyfin") } icon: { Image(systemName: "play.fill") }
                }
                .buttonStyle(.tipsarr(.success, fullWidth: true, capsule: true))
            } else {
                Label { Text(RequestState.available.title) } icon: { Image(systemName: RequestState.available.symbol) }
                    .font(.headline)
                    .foregroundStyle(RequestState.available.color)
                    .frame(maxWidth: .infinity, minHeight: Tokens.Size.touchTarget)
            }
        case .requestAgain:
            if model.mayRequest {
                Button { Task { await startRequest() } } label: {
                    Label { Text("m.detail.request_again") } icon: { Image(systemName: "arrow.counterclockwise") }
                }
                .buttonStyle(.tipsarr(.secondary, fullWidth: true, capsule: true))
                .disabled(model.busy)
            }
        case .failed(let canRetry):
            if canRetry {
                Button { Task { await run { try await model.retryRequest() } } } label: {
                    Label { Text("common.retry") } icon: { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(.tipsarr(.primary, fullWidth: true, capsule: true))
                .disabled(model.busy)
            } else {
                Label { Text(RequestState.failed.title) } icon: { Image(systemName: RequestState.failed.symbol) }
                    .font(.headline)
                    .foregroundStyle(RequestState.failed.color)
                    .frame(maxWidth: .infinity, minHeight: Tokens.Size.touchTarget)
            }
        }
    }

    /// Between the main button and the menu, as a round button like the menu's.
    @ViewBuilder private func trailerButton(_ detail: MediaDetail) -> some View {
        if let key = detail.trailerKey, let url = URL(string: "https://www.youtube.com/watch?v=\(key)") {
            Link(destination: url) {
                Image(systemName: "play.rectangle.fill")
                    .font(.headline)
                    .frame(width: Tokens.Size.touchTarget, height: Tokens.Size.touchTarget)
                    .background(Tokens.palette.muted, in: .circle)
                    .foregroundStyle(Tokens.palette.fg)
            }
            .accessibilityLabel(Text("actions.trailer"))
        }
    }

    private func menu(_ detail: MediaDetail) -> some View {
        Menu {
            Button {
                Task { await run { try await model.toggleWatchlist() } }
            } label: {
                Label { Text(choose(model.flags.watchlisted, "actions.on_watchlist", "actions.watchlist")) }
                    icon: { Image(systemName: model.flags.watchlisted ? "bookmark.fill" : "bookmark") }
            }
            Button {
                Task { await run { try await model.toggleHidden() } }
            } label: {
                Label { Text(choose(model.flags.blocklisted, "actions.show_again", "media.not_interested")) }
                    icon: { Image(systemName: model.flags.blocklisted ? "eye" : "eye.slash") }
            }
            if model.canReport {
                Button { sheet = .report } label: {
                    Label { Text("actions.report_short") } icon: { Image(systemName: "flag") }
                }
            }
            if case .inProgress(_, true) = model.action {
                Button(role: .destructive) { confirmCancel = true } label: {
                    Label { Text("m.request.cancel") } icon: { Image(systemName: "xmark.circle") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .frame(width: Tokens.Size.touchTarget, height: Tokens.Size.touchTarget)
                .background(Tokens.palette.muted, in: .circle)
                .foregroundStyle(Tokens.palette.fg)
        }
        .accessibilityLabel(Text("common.more_actions"))
    }

    @ViewBuilder private var banners: some View {
        switch model.action {
        case .requestAgain:
            let reason = model.request?.declineReason
            Banner(kind: .error, title: reason.map { LText.verbatim(L10n.string("req.reason", $0)) } ?? "m.detail.declined")
        case .failed:
            Banner(kind: .warning, title: "req.failed_generic")
        default:
            EmptyView()
        }
    }

    // MARK: Sections

    private func overview(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            Text("detail.overview").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            if let tagline = detail.tagline {
                Text(verbatim: tagline).font(.subheadline.italic()).foregroundStyle(Tokens.palette.mutedFg)
            }
            if let overview = detail.overview {
                Text(verbatim: overview).font(.callout).lineSpacing(3)
            } else {
                Text("m.detail.no_overview").font(.callout).foregroundStyle(Tokens.palette.mutedFg)
            }
            if !detail.genres.isEmpty {
                FlowLayout(spacing: Tokens.Spacing.sm) {
                    ForEach(detail.genres, id: \.self) { genre in
                        Text(verbatim: genre)
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, Tokens.Spacing.md)
                            .padding(.vertical, Tokens.Spacing.xs + 2)
                            .background(Tokens.palette.muted, in: .capsule)
                    }
                }
            }
        }
    }

    /// The collection (saga) the movie belongs to: the collection backdrop with the name over it, like the web banner.
    /// The gradient keeps the text readable when the server has no backdrop.
    private func collectionBanner(_ detail: MediaDetail, id: Int) -> some View {
        let name = detail.collectionName ?? L10n.string("collection.fallback")
        return NavigationLink(value: CollectionRoute(id: id, name: name)) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(path: detail.collectionBackdropPath, size: .w780) {
                    Tokens.palette.muted
                }
                .frame(maxWidth: .infinity)
                .frame(height: 96)
                .clipped()
                LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.3)], startPoint: .bottom, endPoint: .top)
                VStack(alignment: .leading, spacing: 2) {
                    Text("detail.collection_part")
                        .font(.system(size: 10, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(verbatim: name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(Tokens.Spacing.md)
            }
            .clipShape(.rect(cornerRadius: Tokens.Radius.md))
            .contentShape(.rect(cornerRadius: Tokens.Radius.md))
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }

    private var seasons: some View {
        SeasonList(tmdbId: model.route.tmdbId, seasons: model.regularSeasons, covered: model.coveredSeasons, state: model.request?.state ?? .requested, numberingDiffers: model.detail?.seasonNumberingDiffers ?? false)
    }

    private func facts(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            Text("detail.title_fallback").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                if let status = detail.status, !status.isEmpty {
                    let key = "status.\(status)"
                    let text = AppLanguage.bundle.localizedString(forKey: key, value: status, table: nil)
                    FactRow(label: "fact.status", value: text)
                }
                if let date = detail.releaseDate.flatMap(Self.parseDate) {
                    FactRow(label: "fact.release_date", value: date.formatted(date: .long, time: .omitted))
                }
                if let minutes = detail.runtimeMinutes, minutes > 0 {
                    FactRow(label: "fact.runtime", value: Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
                }
                if let language = detail.originalLanguage, let name = Locale.current.localizedString(forLanguageCode: language) {
                    FactRow(label: "fact.language", value: name.localizedCapitalized)
                }
                if !detail.studios.isEmpty {
                    FactRow(label: detail.type == .tv ? "fact.network" : "fact.studio", value: detail.studios.prefix(3).formatted())
                }
            }
        }
    }

    private static func parseDate(_ text: String) -> Date? {
        try? Date(text, strategy: .iso8601.year().month().day())
    }

    private func cast(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            Text("detail.cast").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                .modifier(DetailColumn())
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Tokens.Spacing.md) {
                    ForEach(detail.cast.prefix(15)) { member in
                        NavigationLink(value: PersonRoute(id: member.id, name: member.name)) {
                        VStack(spacing: Tokens.Spacing.xs) {
                            RemoteImage(path: member.profilePath, size: .w185) {
                                Image(systemName: "person.fill").foregroundStyle(Tokens.palette.mutedFg)
                            }
                            .frame(width: 64, height: 64)
                            .background(Tokens.palette.muted)
                            .clipShape(.circle)
                            Text(verbatim: member.name).font(.caption.weight(.medium)).lineLimit(1)
                            if let character = member.character, !character.isEmpty {
                                Text(verbatim: character).font(.caption2).foregroundStyle(Tokens.palette.mutedFg).lineLimit(1)
                            }
                        }
                        .frame(width: 80)
                        .accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .contentMargins(.horizontal, columnInset, for: .scrollContent)
        }
    }

    private func recommendations(_ detail: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            Text("detail.more_like").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                .modifier(DetailColumn())
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Tokens.Spacing.md) {
                    ForEach(detail.recommendations.prefix(15)) { item in
                        MediaLink(route: item.route, requestable: item.state == nil) {
                            PosterCard(item: item)
                                .frame(width: 110)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .contentMargins(.horizontal, columnInset, for: .scrollContent)
        }
    }

    private var reportRow: some View {
        Button { sheet = .report } label: {
            HStack {
                Label { Text("actions.report_short") } icon: { Image(systemName: "flag") }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Tokens.palette.mutedFg)
            }
            .font(.body.weight(.medium))
            .padding(.horizontal, Tokens.Spacing.lg)
            .frame(minHeight: Tokens.Size.touchTarget + Tokens.Spacing.sm)
            .background(Tokens.palette.card, in: .rect(cornerRadius: Tokens.Radius.md))
            .overlay { RoundedRectangle(cornerRadius: Tokens.Radius.md).strokeBorder(Tokens.palette.border) }
        }
        .buttonStyle(.plain)
    }

    // MARK: Flow

    /// Opens the title in the Swiftfin app when it is installed and knows this server and user, else the Jellyfin web page.
    /// Swiftfin reads `swiftfin://<server id>/<user id>/item/<item id>`; a failed open means no app handles the scheme.
    private func openInJellyfin(web: URL) {
        guard let detail = model.detail, let item = detail.jellyfinItemID, let server = detail.jellyfinServerID, let user = context?.profile.id,
              let app = URL(string: "swiftfin://\(server)/\(user)/item/\(item)") else {
            UIApplication.shared.open(web)
            return
        }
        UIApplication.shared.open(app) { opened in
            if !opened { UIApplication.shared.open(web) }
        }
    }

    private func startRequest() async {
        if await model.prepareRequest() {
            sheet = .request
            return
        }
        do {
            let seasons = model.route.type == .tv ? model.requestableSeasons.map(\.number) : nil
            announce(try await model.submitRequest(seasons: seasons, profileID: nil, folder: nil))
        } catch {
            toast.show(APIError.from(error).localizedMessage, kind: .error)
        }
    }

    private func announce(_ record: RequestRecord) {
        let title = model.route.title
        let key = record.state == .requested ? "media.toast_requested" : (record.dryRun ? "media.toast_approved_dry" : "media.toast_approved")
        toast.show(L10n.string(key, title))
    }

    private func run(_ work: () async throws -> Void) async {
        do { try await work() } catch { toast.show(APIError.from(error).localizedMessage, kind: .error) }
    }
}

/// The centred text column of the detail page.
private struct DetailColumn: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Tokens.Spacing.lg)
            .frame(maxWidth: MediaDetailView.columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

private struct FactRow: View {
    let label: LText
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Tokens.palette.mutedFg)
            Spacer(minLength: Tokens.Spacing.lg)
            Text(verbatim: value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, Tokens.Spacing.sm)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
    }
}
