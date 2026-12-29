import SwiftUI

/// The confirmation before any request: nothing is asked without a press here.
struct RequestPanel: View {
    let model: MediaScreenModel
    let context: TVContext
    var onDone: (RequestRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var options: RequestOptions?
    @State private var quota: QuotaWindow?
    @State private var seasons: Set<Int> = []
    @State private var profileID: Int?
    @State private var folder: String?
    @State private var errorText: String?
    @FocusState private var submitFocused: Bool

    private var detail: MediaDetail? { model.detail }
    private var isShow: Bool { detail?.type == .tv }
    private var canChooseFolder: Bool { context.profile.can(.requestAdvanced) }

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            RemoteImage(path: detail?.posterPath, size: .w500) { PosterPlaceholder(title: detail?.title ?? "") }
                .frame(width: 360, height: 360 * Tokens.Size.posterRatio)
                .clipShape(.rect(cornerRadius: Tokens.Radius.lg))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: L10n.string("req.dialog_title", detail?.title ?? ""))
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: [detail?.year, L10n.string(isShow ? "type.tv" : "type.movie")].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(Tokens.palette.mutedFg)
                }
                if isShow { seasonList }
                if ready, let options { optionRows(options) }
                notes
                HStack(spacing: 28) {
                    Button { Task { await submit() } } label: {
                        Label(model.busy ? "media.requesting" : "media.request", systemImage: "plus")
                    }
                    .focused($submitFocused)
                    .disabled(!ready || model.busy || (isShow && seasons.isEmpty))
                    Button("common.cancel") { dismiss() }
                }
                .focusSection()
            }
            .frame(width: 900, alignment: .leading)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.palette.bg.ignoresSafeArea())
        .defaultFocus($submitFocused, true, priority: .userInitiated)
        .task { await prepare() }
    }

    // MARK: Seasons

    private var seasonList: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("req.which_seasons").font(.headline)
                Spacer()
                let all = !model.requestableSeasons.isEmpty && seasons.count == model.requestableSeasons.count
                Button(all ? "req.select_none" : "req.select_all") {
                    seasons = all ? [] : Set(model.requestableSeasons.map(\.number))
                }
                .font(.callout)
            }
            .focusSection()
            if detail?.seasonNumberingDiffers == true {
                Text("m.detail.seasons_numbering_note").font(.caption).foregroundStyle(Tokens.palette.mutedFg)
            }
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(model.regularSeasons) { season in seasonRow(season) }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .padding(.horizontal, -24)
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: model.regularSeasons.count <= 3)
            .focusSection()
        }
    }

    private func seasonRow(_ season: SeasonInfo) -> some View {
        let covered = !model.isRequestable(season)
        let selected = seasons.contains(season.number)
        let badges = season.badges.isEmpty && covered ? [RequestState.requested] : season.badges
        return Button {
            if selected { seasons.remove(season.number) } else { seasons.insert(season.number) }
        } label: {
            HStack(spacing: 20) {
                Image(systemName: selected || covered ? "checkmark.circle.fill" : "circle")
                Text(verbatim: season.name)
                if season.episodeCount > 0 {
                    Text(verbatim: Plural.text("seasons.episodes", count: season.episodeCount)).font(.caption).opacity(0.6)
                }
                Spacer()
                ForEach(badges, id: \.self) { state in
                    Label { Text(state.title) } icon: { Image(systemName: state.symbol) }.font(.caption)
                }
            }
        }
        .disabled(covered)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Options

    @ViewBuilder private func optionRows(_ options: RequestOptions) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if options.profiles.count > 1 {
                Picker(selection: $profileID) {
                    ForEach(options.profiles) { profile in Text(verbatim: profile.label).tag(Int?.some(profile.id)) }
                } label: {
                    Text("req.quality_profile")
                }
            }
            if canChooseFolder, options.rootFolders.count > 1 {
                Picker(selection: $folder) {
                    ForEach(options.rootFolders) { root in
                        Text(verbatim: "\(root.path) · \(root.freeSpace.formatted(.byteCount(style: .file)))").tag(String?.some(root.path))
                    }
                } label: {
                    Text("req.root_folder")
                }
            }
        }
        .pickerStyle(.menu)
        .focusSection()
    }

    // MARK: Notes

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let quotaText { Text(verbatim: quotaText) }
            Text(autoApproves ? "m.request.admin_note" : "m.request.user_note")
                .foregroundStyle(Tokens.palette.mutedFg)
            if let errorText {
                Label { Text(verbatim: errorText) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .foregroundStyle(Tokens.palette.destructive)
            }
        }
        .font(.callout)
    }

    /// What is left of the request limit; nil when there is none.
    private var quotaText: String? {
        guard let quota, quota.limit > 0 else { return nil }
        if quota.restricted {
            return L10n.string("req.quota_none", quota.resetsAt?.formatted(date: .abbreviated, time: .omitted) ?? "")
        }
        let left = quota.remaining ?? 0
        return Plural.text(isShow ? "req.quota_tv" : "req.quota_movie", count: left, [String(left), String(quota.days)])
    }

    /// A 4K profile needs the 4K auto-approve rights; the normal ones do not cover it.
    private var autoApproves: Bool {
        let p = context.profile
        if p.can(.manageRequests) { return true }
        let uhd = options?.profiles.first { $0.id == profileID }?.uhd ?? false
        if uhd { return p.can(.autoApprove4K) || p.can(isShow ? .autoApprove4KTV : .autoApprove4KMovie) }
        return p.can(.autoApprove) || p.can(isShow ? .autoApproveTV : .autoApproveMovie)
    }

    // MARK: Actions

    private func prepare() async {
        guard let type = detail?.type else { return }
        seasons = Set(model.requestableSeasons.map(\.number))
        async let found = try? context.api.requestOptions(type)
        async let window = try? context.api.myQuota().window(type)
        options = await found ?? nil
        quota = await window ?? nil
        if let options {
            profileID = options.defaultProfileID
            folder = options.defaultFolder.isEmpty ? options.rootFolders.first?.path : options.defaultFolder
        }
        ready = true
        submitFocused = true
    }

    private func submit() async {
        errorText = nil
        do {
            let record = try await model.submit(context, seasons: isShow ? seasons.sorted() : nil,
                                                profileID: options == nil ? nil : profileID,
                                                folder: canChooseFolder ? folder : nil)
            onDone(record)
        } catch {
            errorText = APIError.from(error).localizedMessage
        }
    }
}
