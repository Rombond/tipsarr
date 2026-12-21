import AVFoundation
import SwiftUI
import UIKit

/// The Teasers tab: one trailer per page, swipe up for the next one.
struct TeasersView: View {
    /// This tab is the selected one (wide windows keep every opened tab alive).
    let isSelected: Bool
    @Binding var path: NavigationPath
    /// The server answered "teasers_disabled": the feature was turned off while the tab was open.
    var onUnavailable: () -> Void = {}

    /// Owned by the main screen: the feed loads and the first trailers buffer before this tab is opened.
    let model: TeasersModel
    @State private var current: String?
    @State private var tapPaused = false
    /// Pinched in: the picture fills the screen and most of the interface is hidden.
    @State private var zoomed = false
    /// Pinching hid the interface: it stays hidden until the next trailer or the button that brings it back.
    @State private var uiHidden = false
    @State private var draft: RequestDraft?
    let pool: TeaserVideoPool
    /// Sound stays off for later trailers and launches once the person muted a trailer.
    @AppStorage("teasersMuted") private var muted = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appContext) private var context
    @Environment(\.sidebarWidth) private var sidebarWidth
    @Environment(ToastCenter.self) private var toast
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The screen's own bottom edge (home indicator), without the tab bar: see `cardBottom`.
    @State private var windowBottom: CGFloat = 0

    /// Where the cards' text, buttons and scrub bar sit above. On a phone held sideways the tab bar shrinks to a
    /// button on the side while the feed scrolls, but its full height stays in the safe area: the screen's own edge
    /// lets them sit as low as before the wide-screen work (the full bar covers them while it is open).
    private func cardBottom(_ safeArea: CGFloat) -> CGFloat {
        verticalSizeClass == .compact ? windowBottom : safeArea
    }

    private static let endID = "teasers-end"
    private static let waitID = "teasers-wait"
    private static let audioQueue = DispatchQueue(label: "tipsarr.teasers.audio", qos: .userInitiated)

    init(model: TeasersModel, pool: TeaserVideoPool, isSelected: Bool, path: Binding<NavigationPath>, onUnavailable: @escaping () -> Void = {}) {
        self.model = model
        self.pool = pool
        self.onUnavailable = onUnavailable
        self.isSelected = isSelected
        _path = path
    }

    /// The waiting page is on screen (or is the only page): trailers are being prepared.
    private var waiting: Bool {
        guard isSelected, !model.done else { return false }
        return model.items.isEmpty || current == Self.waitID
    }

    /// Only the visible page plays, and only while the tab is shown, the app is in front and nothing covers the feed.
    private var feedActive: Bool { isSelected && scenePhase == .active && path.isEmpty && draft == nil }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                // The feed fills the whole screen; `insets` tell the cards where the notch, the home bar and the tab bar are.
                let insets = geo.safeAreaInsets
                // The cards cover the safe areas too, so the fold moves down by the top inset in their coordinates.
                let fold = FoldInfo.laptopFold(geo).map { LaptopFold(top: $0.top + insets.top, bottom: $0.bottom + insets.top) }
                content(insets: insets, fold: fold)
                    .frame(width: geo.size.width + insets.leading + insets.trailing, height: geo.size.height + insets.top + insets.bottom)
                    .offset(x: -insets.leading, y: -insets.top)
            }
            .background(Color.black)
            .background(WindowInsetsProbe { windowBottom = $0 }.frame(width: 0, height: 0))
            .toolbar(.hidden, for: .navigationBar)
            // The tab bar stays in landscape too, or the tab could not be left. It only gives way while a pinch hides the interface
            // (the eye button brings it back).
            .toolbarVisibility(uiHidden && !zoomed ? .hidden : .automatic, for: .tabBar)
            .mediaDestinations()
        }
        .task { await model.loadIfNeeded() }
        .onChange(of: model.phase) { _, phase in
            if case .failed(let error) = phase, error.code == "teasers_disabled" {
                toast.show(L10n.string("m.teasers.error"), kind: .error)
                onUnavailable()
            }
        }
        .onChange(of: current) { _, _ in preload() }
        .onChange(of: model.items.isEmpty) { _, _ in updateIdleTimer() }
        .onChange(of: feedActive, initial: true) { _, _ in updateIdleTimer() }
        .onChange(of: tapPaused) { _, _ in updateIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: model.items.count) { _, _ in preload() }
        .onChange(of: isSelected, initial: true) { _, selected in
            // Playback follows the media volume, not the ringer switch. The audio session calls can block for a
            // moment, so they run in order on their own queue and never hold up the tab switch.
            if !selected { zoomed = false; uiHidden = false }
            Self.audioQueue.async {
                let session = AVAudioSession.sharedInstance()
                if selected {
                    try? session.setCategory(.playback, mode: .moviePlayback)
                    try? session.setActive(true)
                } else {
                    try? session.setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
        }
        .sheet(item: $draft) { draft in
            RequestSheet(model: draft.model) { record in
                self.draft = nil
                model.setState(record.state, for: draft.teaserID)
                announce(record, title: draft.model.route.title)
            }
            .tipsarrSheet(detents: nil)
        }
    }

    // MARK: Pages

    @ViewBuilder private func content(insets: EdgeInsets, fold: LaptopFold?) -> some View {
        switch model.phase {
        case _ where model.items.isEmpty && !model.done && !model.placeholders.isEmpty && !model.phase.isFailed:
            placeholderPager(insets: insets)
        case .loading where model.items.isEmpty:
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error) where model.items.isEmpty:
            StateView(symbol: "exclamationmark.triangle", title: "m.teasers.error", message: LText.verbatim(error.localizedMessage),
                      actionTitle: "common.retry") { Task { await model.load() } }
                .background(Tokens.palette.bg)
        default:
            pager(insets: insets, fold: fold)
        }
    }

    /// First visit: the trailers are still downloading on the server, so trending titles (no video) fill the screen meanwhile.
    private func placeholderPager(insets: EdgeInsets) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(model.placeholders) { item in
                    ZStack(alignment: .bottomLeading) {
                        Color.black
                        RemoteImage(path: item.backdropPath ?? item.posterPath, size: .w780) { Color.black }
                            .opacity(0.8)
                        LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
                            HStack(spacing: Tokens.Spacing.sm) {
                                ProgressView().tint(.white)
                                Text("m.teasers.preparing").font(.footnote).foregroundStyle(.white.opacity(0.8))
                            }
                            Button { open(item.route) } label: {
                                Text(verbatim: item.title).font(.title2.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            if let overview = item.overview { Text(verbatim: overview).font(.subheadline).lineLimit(3).foregroundStyle(.white.opacity(0.85)) }
                        }
                        .foregroundStyle(.white)
                        .padding(.leading, Tokens.Spacing.lg + sidebarWidth)
                        .padding(.trailing, Tokens.Spacing.lg)
                        .padding(.bottom, insets.bottom + Tokens.Spacing.xl + 24)
                        .shadow(color: .black.opacity(0.5), radius: 4)
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .clipped()
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity)
        .task(id: waiting) {
            while waiting, !Task.isCancelled {
                if await model.loadMore() != nil { break }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func pager(insets: EdgeInsets, fold: LaptopFold?) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(model.items) { teaser in
                    TeaserPage(
                        teaser: teaser, video: pool.video(for: teaser), isCurrent: current == teaser.id || (current == nil && teaser.id == model.items.first?.id),
                        feedActive: feedActive, paused: tapPaused, muted: muted, uiHidden: uiHidden, bottomInset: cardBottom(insets.bottom), topInset: insets.top,
                        leadingInset: insets.leading, trailingInset: insets.trailing, fold: fold, showsHint: model.items.first?.id == teaser.id,
                        onTap: { tapPaused.toggle() },
                        onZoom: { zoomed = $0; if $0 { uiHidden = true } },
                        onShowUI: { uiHidden = false },
                        onMute: { muted.toggle() },
                        onRequest: { Task { await request(teaser) } },
                        onDetails: { open(teaser) },
                        onWatchlist: { Task { await run { try await model.toggleWatchlist(teaser.id) } } },
                        onHide: { Task { await hide(teaser) } },
                        onFileFailed: { skip(teaser.id) }
                    )
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(teaser.id)
                }
                if model.done {
                    StateView(symbol: "checkmark.circle", title: "m.teasers.done")
                        .padding(.horizontal, Tokens.Spacing.xl)
                        .background(Tokens.palette.bg)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(Self.endID)
                } else {
                    // The next trailers are still downloading on the server: this page waits for them.
                    VStack(spacing: Tokens.Spacing.lg) {
                        ProgressView().tint(.white)
                        Text("m.teasers.preparing").font(.subheadline).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, Tokens.Spacing.xl)
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(Self.waitID)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .scrollDisabled(zoomed)
        // Every page fills the window it lives in. The old phone-shaped column on wide windows left black
        // bands beside it and pushed the info text against the side bar; the pages now adapt by size class.
        .task(id: waiting) {
            // Ask again every few seconds while the person looks at the waiting page.
            while waiting, !Task.isCancelled {
                if let first = await model.loadMore() { current = first; break }
                try? await Task.sleep(for: .seconds(8))
            }
        }
        .onChange(of: current) { _, id in
            tapPaused = false
            uiHidden = false
            if id == Self.endID { model.reachedEnd() } else if id != Self.waitID { Task { await model.visible(id) } }
        }
    }

    // MARK: Actions

    /// The current card and the next one get their video ready (the next one buffers while paused); the rest is released.
    private func preload() {
        guard isSelected else { return }
        let items = model.items
        guard let index = items.firstIndex(where: { $0.id == current }) ?? (current == nil ? 0 : nil), !items.isEmpty else { return }
        let wanted = items[index...].prefix(2)
        pool.keep(Set(wanted.map(\.id)))
        for teaser in wanted { _ = pool.video(for: teaser) }
    }

    /// The screen stays awake only while a trailer is actually playing.
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = feedActive && !tapPaused && !model.items.isEmpty
    }

    private func open(_ route: MediaRoute) {
        path.append(route)
    }

    private func open(_ teaser: Teaser) {
        path.append(teaser.item.route)
    }

    /// Takes a card out and keeps the next one in view.
    private func skip(_ id: String) {
        advance(from: id)
        model.remove(id)
    }

    private func advance(from id: String) {
        guard current == id || (current == nil && model.items.first?.id == id), let index = model.items.firstIndex(where: { $0.id == id }) else { return }
        let next = model.items.indices.contains(index + 1) ? model.items[index + 1].id : (model.done ? Self.endID : nil)
        current = next ?? (index > 0 ? model.items[index - 1].id : nil)
    }

    private func hide(_ teaser: Teaser) async {
        advance(from: teaser.id)
        await run { try await model.hide(teaser.id) }
    }

    private func run(_ work: () async throws -> Void) async {
        do { try await work() } catch { toast.show(APIError.from(error).localizedMessage, kind: .error) }
    }

    private func request(_ teaser: Teaser) async {
        guard let context else { return }
        let detail = MediaDetailModel(route: teaser.item.route, context: context)
        await detail.load()
        if await detail.prepareRequest() {
            draft = RequestDraft(model: detail, teaserID: teaser.id)
            return
        }
        do {
            let seasons = teaser.item.type == .tv ? detail.regularSeasons.map(\.number) : nil
            let record = try await detail.submitRequest(seasons: seasons, profileID: nil, folder: nil)
            model.setState(record.state, for: teaser.id)
            announce(record, title: teaser.item.title)
        } catch {
            toast.show(APIError.from(error).localizedMessage, kind: .error)
        }
    }

    private func announce(_ record: RequestRecord, title: String) {
        let key = record.state == .requested ? "media.toast_requested" : (record.dryRun ? "media.toast_approved_dry" : "media.toast_approved")
        toast.show(L10n.string(key, title))
    }
}

/// A request that needs the sheet (quality profile or seasons to choose).
private struct RequestDraft: Identifiable {
    let id = UUID()
    let model: MediaDetailModel
    let teaserID: String
}

// MARK: Page

private struct TeaserPage: View {
    let teaser: Teaser
    /// The native player of this card.
    let video: TeaserVideo
    let isCurrent: Bool
    let feedActive: Bool
    let paused: Bool
    let muted: Bool
    let uiHidden: Bool
    let bottomInset: CGFloat
    let topInset: CGFloat
    /// Sideways, the notch side: the title and description keep clear of it, the action buttons do not.
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    /// Duo half folded like a laptop: the picture above the fold, the title and buttons below it.
    let fold: LaptopFold?
    let showsHint: Bool
    var onTap: () -> Void
    var onZoom: (Bool) -> Void
    var onShowUI: () -> Void
    var onMute: () -> Void
    var onRequest: () -> Void
    var onDetails: () -> Void
    var onWatchlist: () -> Void
    var onHide: () -> Void
    var onFileFailed: () -> Void

    @Environment(\.appContext) private var context
    /// An iPhone turned sideways: too short for a column of five buttons above the tab bar.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// A wide window (tablet): room for the five buttons in a row at the bottom right.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.sidebarWidth) private var sidebarWidth
    /// Where the free part of the window starts: the safe area already holds the side bar when the system reports it
    /// there (it moves with the bar, no delay); the measured bar covers the case where it does not. Not their sum,
    /// which left a gap beside the bar.
    private var leadEdge: CGFloat { max(leadingInset, sidebarWidth) }
    /// Hold on a side of the page: 2x speed.
    @State private var fast = false
    /// A finger is on the progress bar.
    @State private var scrubbing = false
    @State private var overviewOpen = false
    /// Height of the whole description: the open block is exactly that tall, capped at 180 pt (then it scrolls).
    @State private var overviewHeight: CGFloat = 0
    private var phoneSideways: Bool { verticalSizeClass == .compact && fold == nil }
    /// Pinch scale while the fingers are down; it springs back to 1 on release.
    @GestureState private var live = Pinch()

    private struct Pinch: Equatable {
        var scale: CGFloat = 1
        var anchor: UnitPoint = .center
    }

    /// Fingers are pinching: the interface is hidden.
    private var zoomed: Bool { live.scale > 1.01 }
    private var hidden: Bool { uiHidden || zoomed }

    private var playing: Bool { isCurrent && feedActive }
    private var wantsPlay: Bool { playing && !paused }
    private var loopCount: Int { video.loops }

    var body: some View {
        ZStack {
            Color.black
            RemoteImage(path: teaser.item.backdropPath ?? teaser.item.posterPath, size: .w780) { Color.black }
                .opacity(0.55)
                .blur(radius: 24)
            TeaserVideoView(video: video)
                .id(ObjectIdentifier(video))
                // Beside the side bar, not under it: the picture fits the part of the window the bar leaves free and
                // follows the bar when it folds into a top bar. The blurred backdrop still fills the window.
                .padding(.leading, sidebarWidth > 0 ? leadEdge : 0)
                .scaleEffect(live.scale, anchor: live.anchor)
                .animation(live.scale == 1 ? .spring(duration: 0.3) : nil, value: live.scale)
                .ignoresSafeArea()
                .opacity(video.isReady ? 1 : 0)
                .animation(.easeIn(duration: 0.2), value: video.isReady)
                .onChange(of: wantsPlay, initial: true) { _, play in video.set(playing: play, muted: muted) }
                .onChange(of: muted) { _, now in video.set(playing: wantsPlay, muted: now) }
                .onChange(of: fast) { _, now in video.setFast(now) }
                .onChange(of: video.failed) { _, failed in if failed { onFileFailed() } }
                .modifier(UpperArea(fold: fold))
            if let fold { Color.black.padding(.top, fold.top) }
            Group {
                if playing, !video.isReady, !paused { ProgressView().tint(.white).allowsHitTesting(false) }
                touchLayer
                if paused && playing {
                    Image(systemName: "play.fill").font(.system(size: 56)).foregroundStyle(.white.opacity(0.85)).allowsHitTesting(false)
                }
            }
            .modifier(UpperArea(fold: fold))
            if !hidden {
                if let fold {
                    laptopOverlay(fold)
                } else {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
                    overlay
                }
            }
            if video.isReady, !hidden {
                if let fold {
                    // Along the top of the lower half, right under the picture.
                    scrubBar(video).padding(.top, fold.bottom).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    VStack {
                        Spacer()
                        // A dragged control stays clear of the corners: on a tablet the bar also stops short of the edges.
                        scrubBar(video)
                            .padding(.bottom, bottomInset)
                            // On a tablet the bar also stops short of the side bar, which covers the window without being a safe area.
                            .padding(.leading, horizontalSizeClass == .regular ? Tokens.Spacing.lg + leadEdge : 0)
                            .padding(.trailing, horizontalSizeClass == .regular ? Tokens.Spacing.lg + trailingInset : 0)
                    }
                }
            }
            if fast { speedBadge }
            if uiHidden && !zoomed { showUIButton }
        }
        .clipped()
        .simultaneousGesture(
            MagnifyGesture()
                .updating($live) { value, state, _ in
                    guard isCurrent else { return }
                    state = Pinch(scale: min(max(value.magnification, 1), 4), anchor: value.startAnchor)
                }
        )
        // A gesture state resets by itself when the fingers lift or the system cancels the gesture.
        .onChange(of: zoomed) { _, now in onZoom(now) }
        .onChange(of: isCurrent) { _, current in if !current { fast = false; scrubbing = false } }
    }

    /// Tap anywhere pauses; holding on a side (like TikTok) plays at 2x until the finger lifts.
    private var touchLayer: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                edge.frame(width: geo.size.width * 0.28)
                Color.clear.contentShape(.rect).onTapGesture(perform: onTap)
                edge.frame(width: geo.size.width * 0.28)
            }
        }
    }

    private var edge: some View {
        Color.clear.contentShape(.rect)
            .onTapGesture(perform: onTap)
            .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 60, perform: { fast = true }, onPressingChanged: { pressing in
                if !pressing { fast = false }
            })
    }

    /// Brings the interface back after a zoom hid it.
    private var showUIButton: some View {
        VStack {
            HStack {
                Spacer()
                Button(action: onShowUI) {
                    Image(systemName: "eye")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("m.teasers.show_interface"))
            }
            .padding(.top, topInset + Tokens.Spacing.md)
            .padding(.trailing, Tokens.Spacing.lg)
            Spacer()
        }
    }

    private var speedBadge: some View {
        VStack {
            Label { Text(verbatim: "2×") } icon: { Image(systemName: "forward.fill") }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, Tokens.Spacing.md).padding(.vertical, Tokens.Spacing.sm)
                .background(.black.opacity(0.5), in: .capsule)
                .padding(.top, topInset + Tokens.Spacing.lg)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    /// The progress line along the bottom edge: drag it to go forward or back.
    private func scrubBar(_ video: TeaserVideo) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Color.clear
                Rectangle().fill(.white.opacity(0.25)).frame(height: scrubbing ? 8 : 3)
                Rectangle().fill(.white.opacity(0.9)).frame(width: geo.size.width * video.progress, height: scrubbing ? 8 : 3)
            }
            .contentShape(.rect)
            .animation(.easeOut(duration: 0.12), value: scrubbing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !scrubbing { scrubbing = true; video.beginScrub() }
                        video.scrub(to: drag.location.x / max(geo.size.width, 1))
                    }
                    .onEnded { _ in
                        scrubbing = false
                        video.endScrub()
                    }
            )
        }
        .frame(height: 28)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var overlay: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: Tokens.Spacing.lg) {
                info
                actions
            }
            // A phone held sideways: the text sits one margin inside the picture (flush with its edge it looked cut),
            // and the buttons hug the screen's right edge, outside the picture, as before the wide-screen work.
            // Elsewhere both sides keep clear of the Dynamic Island and the home indicator.
            .padding(.leading, Tokens.Spacing.lg + leadEdge + (phoneSideways ? Tokens.Spacing.lg : 0))
            .padding(.trailing, Tokens.Spacing.lg + (phoneSideways ? 0 : trailingInset))
            .padding(.bottom, max(bottomInset, Tokens.Spacing.lg) + Tokens.Spacing.md + 24)
        }
        .environment(\.colorScheme, .dark)
    }

    /// Laptop posture: the lower half holds the title, the description and the buttons in a row (the picture is above the fold).
    private func laptopOverlay(_ fold: LaptopFold) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            info
            actions
        }
        .padding(.top, fold.bottom + 28)
        .padding(.leading, Tokens.Spacing.lg + leadEdge)
        .padding(.trailing, Tokens.Spacing.lg + trailingInset)
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
            Button(action: onDetails) {
                Text(verbatim: teaser.item.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            HStack(spacing: Tokens.Spacing.sm) {
                Text(teaser.item.type == .tv ? "m.poster.tv" : "m.poster.movie")
                if let year = teaser.item.releaseYear { Text(verbatim: "· \(year)") }
                if teaser.item.voteAverage > 0 {
                    Text(verbatim: "·")
                    RatingLabel(input: RatingInput(type: teaser.item.type, tmdbId: teaser.item.tmdbId, tmdb: teaser.item.voteAverage), textColor: .white.opacity(0.85))
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.85))
            if scrubbing {
                Text(verbatim: "\(Self.clock(video.currentTime)) / \(Self.clock(video.duration))")
                    .font(.title3.weight(.semibold).monospacedDigit())
            } else if let overview = teaser.item.overview {
                overviewText(overview)
            }
            if showsHint, loopCount >= 2 {
                Label { Text("m.teasers.swipe_hint") } icon: { Image(systemName: "chevron.up") }
                    .font(.footnote).foregroundStyle(.white.opacity(0.7)).padding(.top, Tokens.Spacing.xs)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shadow(color: .black.opacity(0.5), radius: 4)
    }

    /// Two lines; a tap shows all of it (scrollable past 180 pt) and a second tap folds it back.
    @ViewBuilder private func overviewText(_ overview: String) -> some View {
        let text = Text(verbatim: overview).font(.subheadline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.leading)
        Group {
            if overviewOpen {
                // Exactly as tall as the text (capped): a scroll view, or a frame with a maximum height, takes all the
                // room it is offered, so a few more lines pushed the block far up with space above and below.
                ScrollView {
                    text.frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(height: min(overviewHeight, 180))
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            } else {
                text.lineLimit(2)
                    // The full height, measured while folded: measured only once open, the first tap laid the block out
                    // with a wrong height for a frame (the title jumped up, then back).
                    .background(alignment: .top) {
                        text.frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { overviewHeight = $0 }
                    }
            }
        }
        .contentShape(.rect)
        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { overviewOpen.toggle() } }
    }

    private var actions: some View {
        // A column on a phone, upright or sideways (the bar shrinks out of the way sideways); a row in the laptop
        // posture and on a tablet. A large phone sideways is regular wide but compact high, so it is still a phone.
        let column = fold == nil && (horizontalSizeClass == .compact || verticalSizeClass == .compact)
        let layout = column ? AnyLayout(VStackLayout(spacing: Tokens.Spacing.lg)) : AnyLayout(HStackLayout(spacing: Tokens.Spacing.lg))
        return layout {
            if let state = teaser.item.state {
                circle(state.symbol, label: state.title, tint: state.color) {}.disabled(true)
            } else if context?.profile.mayRequest(teaser.item.type) ?? false {
                circle("plus", label: "media.request", action: onRequest)
            }
            circle("info.circle", label: "media.view_details", action: onDetails)
            circle(teaser.watchlisted ? "bookmark.fill" : "bookmark", label: teaser.watchlisted ? "actions.on_watchlist" : "actions.watchlist", action: onWatchlist)
            circle("eye.slash", label: "media.not_interested", action: onHide)
            circle(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: muted ? "m.teasers.unmute" : "m.teasers.mute", action: onMute)
        }
    }

    private func circle(_ symbol: String, label: LText, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .background(.black.opacity(0.4), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// Width of the tab view's side bar when the bar sits on the side (iPad, the Duo): 0 while the bar is at the
/// bottom of the phone. The feed's buttons and text stay clear of it, because the bar covers the window
/// without being part of the safe area.
private struct SidebarWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var sidebarWidth: CGFloat {
        get { self[SidebarWidthKey.self] }
        set(newValue) { self[SidebarWidthKey.self] = newValue }
    }
}

/// Keeps a layer of the card in the area above the fold (the whole card when there is none).
private struct UpperArea: ViewModifier {
    let fold: LaptopFold?

    func body(content: Content) -> some View {
        if let fold {
            content.frame(height: fold.top).frame(maxHeight: .infinity, alignment: .top)
        } else {
            content
        }
    }
}

/// Reports the window's bottom safe area (the home indicator), which bars inside the window do not change.
private struct WindowInsetsProbe: UIViewRepresentable {
    var onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.onChange = onChange
        return probe
    }
    func updateUIView(_ probe: Probe, context: Context) { probe.onChange = onChange }

    final class Probe: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var last: CGFloat?

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }
        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }
        private func report() {
            guard let bottom = window?.safeAreaInsets.bottom, bottom != last else { return }
            last = bottom
            DispatchQueue.main.async { [onChange] in onChange?(bottom) }
        }
    }
}
