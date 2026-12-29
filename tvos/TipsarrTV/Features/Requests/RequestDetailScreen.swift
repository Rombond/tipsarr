import SwiftUI

/// One request and how far it is, as on iOS. Cancelling lives here.
struct RequestDetailScreen: View {
    /// False when the title page is what opened it.
    let linksToTitle: Bool
    @State private var record: RequestRecord
    @State private var confirmCancel = false
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @Environment(\.dismiss) private var dismiss

    init(record: RequestRecord, linksToTitle: Bool) {
        _record = State(initialValue: record)
        self.linksToTitle = linksToTitle
    }

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(spacing: 28) {
                RemoteImage(path: record.posterPath, size: .w500) { PosterPlaceholder(title: record.title) }
                    .frame(width: 360, height: 360 * Tokens.Size.posterRatio)
                    .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                    .accessibilityHidden(true)
                actions
            }
            .frame(width: 440)
            .focusSection()
            details
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Tokens.palette.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .confirmationDialog(Text(verbatim: L10n.string("m.request.cancel_confirm", record.title)), isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("m.request.cancel", role: .destructive) { Task { await cancel() } }
            Button("m.request.keep", role: .cancel) {}
        }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("common.dismiss", role: .cancel) {}
        }
    }

    // MARK: Actions

    private var canRetry: Bool { record.state == .failed && context?.profile.can(.manageRequests) == true }

    private var actions: some View {
        VStack(spacing: 20) {
            if linksToTitle, record.tmdbId > 0 {
                Button {
                    openRoute(.media(MediaRoute(type: record.type, tmdbId: record.tmdbId, title: record.title)))
                } label: {
                    Text("m.requests.open_title").frame(maxWidth: .infinity)
                }
            }
            if canRetry {
                Button { Task { await retry() } } label: {
                    Label("common.retry", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
            }
            if record.isOpen {
                Button(role: .destructive) { confirmCancel = true } label: {
                    Text("m.request.cancel").frame(maxWidth: .infinity)
                }
            }
        }
        .disabled(busy)
    }

    private func reload() async {
        guard let context, let fresh = try? await context.api.request(id: record.id), !Task.isCancelled else { return }
        record = fresh
    }

    private func retry() async {
        await run { context in record = try await context.api.retryRequest(id: record.id) }
    }

    private func cancel() async {
        await run { context in
            try await context.api.deleteRequest(id: record.id)
            RequestLookup.shared.reset()
            RequestMarks.shared.set(nil, type: record.type, tmdbId: record.tmdbId)
            dismiss()
        }
    }

    private func run(_ work: (TVContext) async throws -> Void) async {
        guard let context else { return }
        busy = true
        defer { busy = false }
        do { try await work(context) } catch { failure = APIError.from(error).localizedMessage }
    }

    // MARK: Details

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: record.title).font(.title2.weight(.bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(record.type == .tv ? "type.tv" : "type.movie").foregroundStyle(Tokens.palette.mutedFg)
                    if record.state == .declined || record.state == .failed {
                        Text(verbatim: problem).font(.callout).foregroundStyle(record.state.color)
                    }
                }
                if record.state == .downloading, let percent = record.progressPercent { download(percent) }
                RequestTimeline(record: record)
                if !record.seasons.isEmpty { seasons }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .frame(width: 1000)
    }

    private var problem: String {
        if record.state == .declined {
            return record.declineReason.map { L10n.string("req.reason", $0) } ?? L10n.string("m.detail.declined")
        }
        return (context?.profile.can(.manageRequests) == true ? record.error : nil) ?? L10n.string("req.failed_generic")
    }

    private func download(_ percent: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: Double(min(100, max(0, percent))), total: 100).tint(RequestState.downloading.color)
            HStack(spacing: 24) {
                Text(verbatim: L10n.string("req.stage.downloading_pct", percent))
                if let eta = record.etaSeconds, eta > 0 {
                    Text(Duration.seconds(eta), format: .units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
                }
            }
            .font(.callout)
            .foregroundStyle(Tokens.palette.mutedFg)
        }
        .accessibilityElement(children: .combine)
    }

    /// How much of each requested season Sonarr has or is downloading.
    private var seasons: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 48), count: 2), spacing: 20) {
            ForEach(record.seasons.sorted(), id: \.self) { number in
                let percent = record.seasonProgress[number]
                HStack(spacing: 20) {
                    Text(verbatim: L10n.string("req.season_badge", String(number))).fontWeight(.semibold)
                    ProgressView(value: Double(min(100, max(0, percent ?? 0))), total: 100)
                        .tint(percent == 100 ? Tokens.Status.available : Tokens.Status.downloading)
                    Text(verbatim: percent.map { "\($0)%" } ?? "–")
                        .monospacedDigit()
                        .foregroundStyle(Tokens.palette.mutedFg)
                        .frame(minWidth: 80, alignment: .trailing)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
        // More seasons than the screen holds: the focus is what scrolls on Apple TV.
        .focusable(record.seasons.count > 12)
    }
}

/// The steps of a request with their dates: done, current, to come.
private struct RequestTimeline: View {
    let record: RequestRecord

    private enum Status { case done, current, todo, failed }
    private struct Step: Identifiable {
        var state: RequestState
        var status: Status
        var id: RequestState { state }
    }

    private var steps: [Step] {
        switch record.state {
        case .declined: return [Step(state: .requested, status: .done), Step(state: .declined, status: .failed)]
        case .failed: return [Step(state: .requested, status: .done), Step(state: .approved, status: .done), Step(state: .failed, status: .failed)]
        default:
            let order: [RequestState] = [.requested, .approved, .searching, .downloading, .available]
            let current = order.firstIndex(of: record.state == .partial ? .available : record.state) ?? 0
            return order.enumerated().map { index, state in
                Step(state: state, status: record.state == .available || index < current ? .done : index == current ? .current : .todo)
            }
        }
    }

    var body: some View {
        let steps = steps
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                HStack(alignment: .top, spacing: 28) {
                    VStack(spacing: 0) {
                        marker(step.status).font(.system(size: 38)).frame(height: 44)
                        if step.id != steps.last?.id {
                            Rectangle()
                                .fill(step.status == .done ? Tokens.Status.available : Tokens.palette.border)
                                .frame(width: 3, height: 44)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.state.title)
                            .font(.headline.weight(step.status == .todo ? .medium : .bold))
                            .foregroundStyle(step.status == .todo ? Tokens.palette.mutedFg : Tokens.palette.fg)
                        if step.status != .todo, let detail = detail(step.state) {
                            Text(verbatim: detail).font(.caption).foregroundStyle(Tokens.palette.mutedFg)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// When it happened and who did it. Servers older than 0.11 only give the request date and who decided.
    private func detail(_ state: RequestState) -> String? {
        let event = record.event(state)
        let at = event?.at ?? (state == .requested ? record.createdAt : nil)
        let date = at.map {
            (record.approximateHistory && state != .requested ? "≈ " : "") + $0.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        let name = state == .requested ? nil : event?.by ?? (state == .approved || state == .declined ? record.decidedBy : nil)
        let who = name.flatMap { $0.isEmpty ? nil : L10n.string("m.request.approved_by", $0) }
        let line = [date, who].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    @ViewBuilder private func marker(_ status: Status) -> some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Tokens.Status.available)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Tokens.Status.failed)
        case .current: Image(systemName: "circle.dotted.circle").foregroundStyle(Tokens.Status.downloading)
        case .todo: Image(systemName: "circle").foregroundStyle(Tokens.palette.border)
        }
    }
}
