import Observation
import SwiftUI

/// The signed-in person's requests. No approval here.
struct RequestsScreen: View {
    @Environment(\.tvContext) private var context
    @Environment(\.openRoute) private var openRoute
    @State private var records: [RequestRecord]?
    @State private var error: APIError?
    @State private var filter: RequestFilter = .all
    @State private var cancelling: RequestRecord?
    @State private var failure: String?
    @State private var reloads = 0

    private var active: Bool { records?.contains { [.requested, .approved, .searching, .downloading].contains($0.state) } ?? false }
    private var shown: [RequestRecord] { (records ?? []).filter { Self.matches($0, filter) } }

    var body: some View {
        Group {
            if let records {
                if records.isEmpty {
                    MessageView(symbol: "tray", title: "requests.empty_all", message: "requests.empty_hint") { reloads += 1 }
                } else {
                    list
                }
            } else if let error {
                MessageView(symbol: "exclamationmark.triangle", title: .verbatim(error.localizedMessage)) { reloads += 1 }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Cancelled when the screen leaves; refreshes while something is still moving.
        .task(id: reloads) {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
                if active || records == nil { await load() }
            }
        }
        .confirmationDialog(Text(verbatim: L10n.string("m.request.cancel_confirm", cancelling?.title ?? "")),
                            isPresented: Binding { cancelling != nil } set: { if !$0 { cancelling = nil } },
                            titleVisibility: .visible, presenting: cancelling) { record in
            Button("m.request.cancel", role: .destructive) { Task { await cancel(record) } }
            Button("m.request.keep", role: .cancel) {}
        }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button("common.dismiss", role: .cancel) {}
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 32) {
                Picker(selection: $filter) {
                    ForEach(RequestFilter.allCases, id: \.self) { item in
                        Text(verbatim: "\(item.title.resolved) (\(records?.filter { Self.matches($0, item) }.count ?? 0))").tag(item)
                    }
                } label: {
                    Text("requests.tabs_aria")
                }
                .pickerStyle(.segmented)
                .focusSection()
                if shown.isEmpty {
                    Text(verbatim: L10n.string("requests.empty_tab", filter.title.resolved))
                        .foregroundStyle(Tokens.palette.mutedFg)
                        .padding(.top, 120)
                } else {
                    LazyVStack(spacing: 28) {
                        ForEach(shown) { record in row(record) }
                    }
                    .focusSection()
                }
            }
            .frame(maxWidth: 1500)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }

    private func row(_ record: RequestRecord) -> some View {
        HStack(spacing: 32) {
            Button {
                if record.tmdbId > 0 { openRoute(.media(MediaRoute(type: record.type, tmdbId: record.tmdbId, title: record.title))) }
            } label: {
                RequestRow(record: record)
            }
            .buttonStyle(.card)
            // Keeps the rows aligned when there is nothing to cancel.
            ZStack {
                if record.isOpen {
                    Button("common.cancel") { cancelling = record }
                        .accessibilityLabel(Text(verbatim: "\(L10n.string("m.request.cancel")), \(record.title)"))
                }
            }
            .frame(width: 220)
        }
        .focusSection()
    }

    private func load() async {
        guard let context else { return }
        do {
            let loaded = try await context.api.myRequests()
            records = loaded
            error = nil
            // Newest first: the newest request of a title decides its badge.
            var seen = Set<String>()
            for record in loaded where seen.insert("\(record.type.rawValue)-\(record.tmdbId)").inserted && record.isOpen {
                RequestMarks.shared.set(record.state, type: record.type, tmdbId: record.tmdbId)
            }
        } catch {
            if !Task.isCancelled, records == nil { self.error = APIError.from(error) }
        }
    }

    private func cancel(_ record: RequestRecord) async {
        guard let context else { return }
        do {
            try await context.api.deleteRequest(id: record.id)
            records?.removeAll { $0.id == record.id }
            RequestMarks.shared.set(nil, type: record.type, tmdbId: record.tmdbId)
        } catch {
            failure = APIError.from(error).localizedMessage
        }
        reloads += 1
    }

    private static func matches(_ record: RequestRecord, _ filter: RequestFilter) -> Bool {
        switch filter {
        case .all: true
        case .pending: record.state == .requested
        case .approved: [.approved, .searching, .downloading].contains(record.state)
        case .available: record.state == .available
        case .declined: record.state == .declined
        case .failed: record.state == .failed
        }
    }
}

private struct RequestRow: View {
    let record: RequestRecord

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
