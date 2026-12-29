import SwiftUI

/// The requests: the person's own, or everyone's for people allowed to see them (as on iOS). No approval here.
struct RequestsScreen: View {
    @Environment(\.tvContext) private var context
    @State private var model: RequestsModel?

    var body: some View {
        Group {
            if let model { RequestList(model: model) } else { Color.clear }
        }
        .onAppear {
            guard model == nil, let context else { return }
            let manages = context.profile.can(.manageRequests)
            model = RequestsModel(api: context.api, canManage: manages, canViewAll: context.profile.can(.requestView))
        }
    }
}

private struct RequestList: View {
    let model: RequestsModel
    @Environment(\.openRoute) private var openRoute
    @State private var filter: RequestFilter = .all
    @State private var reloads = 0
    /// What the list holds.
    @State private var shown: LoadKey?

    private struct LoadKey: Equatable {
        var filter: RequestFilter
        var reloads: Int
    }

    private var active: Bool { model.items.contains { [.requested, .approved, .searching, .downloading].contains($0.state) } }

    var body: some View {
        Group {
            switch model.phase {
            case .idle, .loading: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                MessageView(symbol: "exclamationmark.triangle", title: .verbatim(error.localizedMessage)) { reloads += 1 }
            case .loaded where filter == .all && model.items.isEmpty:
                MessageView(symbol: "tray", title: "requests.empty_all", message: "requests.empty_hint") { reloads += 1 }
            case .loaded: list
            }
        }
        // Cancelled when the screen leaves; refreshes while something is still moving.
        .task(id: LoadKey(filter: filter, reloads: reloads)) {
            // Coming back from a request keeps the place in the list.
            if shown == LoadKey(filter: filter, reloads: reloads), model.phase == .loaded {
                await model.refresh()
            } else {
                await model.load(filter)
                shown = LoadKey(filter: filter, reloads: reloads)
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
                if active { await model.refresh() }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 32) {
                Picker(selection: $filter) {
                    ForEach(RequestFilter.allCases, id: \.self) { item in
                        Text(verbatim: "\(item.title.resolved) (\(model.counts.count(item)))").tag(item)
                    }
                } label: {
                    Text("requests.tabs_aria")
                }
                .pickerStyle(.segmented)
                .focusSection()
                if model.items.isEmpty {
                    Text(verbatim: L10n.string("requests.empty_tab", filter.title.resolved))
                        .foregroundStyle(Tokens.palette.mutedFg)
                        .padding(.top, 120)
                } else {
                    LazyVStack(spacing: 28) {
                        ForEach(model.items) { record in
                            Button { openRoute(.request(record, linksToTitle: true)) } label: {
                                RequestRow(record: record, showsRequester: model.canViewAll)
                            }
                            .buttonStyle(.card)
                            .task { await model.loadMore(after: record) }
                        }
                    }
                    .focusSection()
                }
            }
            .frame(maxWidth: 1500)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }
}

private struct RequestRow: View {
    let record: RequestRecord
    let showsRequester: Bool

    var body: some View {
        HStack(spacing: 32) {
            RemoteImage(path: record.posterPath, size: .w185) { PosterPlaceholder(title: "") }
                .frame(width: 100, height: 100 * Tokens.Size.posterRatio)
                .clipShape(.rect(cornerRadius: Tokens.Radius.sm))
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: record.title).font(.headline).lineLimit(1)
                Text(verbatim: details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Label {
                    Text(verbatim: stateText)
                } icon: {
                    Image(systemName: record.state.symbol).foregroundStyle(record.state.color)
                }
                .font(.callout)
                if record.state == .downloading, let percent = record.progressPercent {
                    ProgressView(value: Double(min(100, max(0, percent))), total: 100)
                        .frame(maxWidth: 600)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Tokens.palette.card)
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts = [L10n.string(record.type == .tv ? "type.tv" : "type.movie")]
        if !record.seasons.isEmpty {
            parts.append(Plural.text("req.seasons", count: record.seasons.count, [record.seasons.sorted().map(String.init).formatted()]))
        }
        if record.createdAt.timeIntervalSince1970 > 0 {
            parts.append(L10n.string("m.requests.requested_ago", record.createdAt.formatted(.relative(presentation: .named))))
        }
        if showsRequester, let name = record.requestedBy, !name.isEmpty { parts.append(L10n.string("m.request.approved_by", name)) }
        return parts.joined(separator: " · ")
    }

    private var stateText: String {
        switch record.state {
        case .downloading:
            record.progressPercent.map { L10n.string("req.stage.downloading_pct", $0) } ?? record.state.title.resolved
        case .declined:
            record.declineReason.map { "\(record.state.title.resolved) · \(L10n.string("req.reason", $0))" } ?? record.state.title.resolved
        default:
            record.state.title.resolved
        }
    }
}
