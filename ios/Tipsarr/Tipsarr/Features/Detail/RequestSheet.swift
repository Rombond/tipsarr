import SwiftUI

/// Movie: quality profile (+ folder). Show: seasons, quality profile (+ folder).
struct RequestSheet: View {
    let model: MediaDetailModel
    var onDone: (RequestRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSeasons: Set<Int> = []
    @State private var profileID: Int?
    @State private var folder: String?
    @State private var errorText: String?
    @State private var formHeight: CGFloat = 460
    @State private var actionsHeight: CGFloat = 100
    /// The sheet's bottom safe area (iPhone home indicator): the buttons need less padding above it.
    @State private var bottomInset: CGFloat = 0

    private var detail: MediaDetail? { model.detail }

    /// What is left of the request limit ("2 movie requests left in the next 7 days"); nil when there is no limit.
    private var quotaText: String? {
        guard let q = model.quota, q.limit > 0 else { return nil }
        if q.restricted {
            return L10n.string("req.quota_none", q.resetsAt?.formatted(date: .abbreviated, time: .omitted) ?? "")
        }
        let left = q.remaining ?? 0
        return Plural.text(isTV ? "req.quota_tv" : "req.quota_movie", count: left, [String(left), String(q.days)])
    }
    private var isTV: Bool { model.route.type == .tv }
    private var selectable: [SeasonInfo] { model.requestableSeasons }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                header
                if isTV { seasonPicker }
                if let options = model.options { optionRows(options) }
                if let quota = quotaText { Text(verbatim: quota).font(.footnote.weight(.medium)) }
                Text(choose(model.autoApproves(uhd: model.options?.profiles.first { $0.id == profileID }?.uhd ?? false), "m.request.admin_note", "m.request.user_note"))
                    .font(.footnote)
                    .foregroundStyle(Tokens.palette.mutedFg)
                if let errorText { Banner(kind: .error, title: LText.verbatim(errorText)) }
            }
            .padding(Tokens.Spacing.xl)
            .padding(.top, Tokens.Spacing.md)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { formHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Pinned under the form: whatever height the sheet gets (a shorter detent, a long list of seasons, an iPad
        // window), Request and Cancel stay on screen and the form scrolls above them.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actions
                .padding(.horizontal, Tokens.Spacing.xl)
                .padding(.bottom, bottomInset > 0 ? Tokens.Spacing.sm : Tokens.Spacing.xl)
                .background(Tokens.palette.bg)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { actionsHeight = $0 }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.bottom }) { bottomInset = $0 }
        // Only as tall as the form needs (a movie), up to the full height (a long list of seasons).
        .fittedSheetDetents(formHeight + actionsHeight, pinnedFooter: true)
        .onAppear(perform: setDefaults)
    }

    private var actions: some View {
        VStack(spacing: Tokens.Spacing.sm) {
            Button { Task { await submit() } } label: {
                Label {
                    if model.busy { Text("media.requesting") } else { Text("media.request") }
                } icon: { Image(systemName: "plus") }
            }
            .buttonStyle(.tipsarr(.primary, fullWidth: true))
            .disabled(model.busy || (isTV && selectedSeasons.isEmpty))
            Button("common.cancel") { dismiss() }
                .buttonStyle(.tipsarr(.tonal, fullWidth: true))
        }
    }

    private var header: some View {
        HStack(spacing: Tokens.Spacing.md) {
            RemoteImage(path: detail?.posterPath, size: .w185) {
                Image(systemName: "film").foregroundStyle(Tokens.palette.mutedFg)
            }
            .frame(width: 56, height: 56 * Tokens.Size.posterRatio)
            .background(Tokens.palette.muted)
            .clipShape(.rect(cornerRadius: Tokens.Radius.sm))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.route.title).font(.headline).lineLimit(2)
                Text(verbatim: [detail?.year, isTV ? L10n.string("type.tv") : L10n.string("type.movie")].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(Tokens.palette.mutedFg)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Seasons

    private var seasonPicker: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            HStack {
                Text("req.which_seasons").font(.title3.weight(.semibold))
                Spacer()
                Button {
                    selectedSeasons = allSelected ? [] : Set(selectable.map(\.number))
                } label: {
                    Text(choose(allSelected, "req.select_none", "req.select_all"))
                }
                .font(.subheadline)
                .disabled(selectable.isEmpty)
            }
            if model.detail?.seasonNumberingDiffers == true {
                Text("m.detail.seasons_numbering_note").font(.footnote).foregroundStyle(Tokens.palette.mutedFg)
            }
            ForEach(model.regularSeasons) { season in
                let inLibrary = season.isComplete
                let tracked = season.monitored && !inLibrary
                let covered = !model.isRequestable(season)
                Button { toggle(season.number) } label: {
                    HStack(spacing: Tokens.Spacing.md) {
                        Image(systemName: selectedSeasons.contains(season.number) || covered ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(covered ? Tokens.palette.mutedFg : Tokens.palette.fg)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: season.name).font(.body.weight(.semibold))
                            // 0 = the count is unknown: no count rather than "0 episodes".
                            if season.episodeCount > 0 {
                                Text(verbatim: Plural.text("seasons.episodes", count: season.episodeCount))
                                    .font(.footnote).foregroundStyle(Tokens.palette.mutedFg)
                            }
                        }
                        Spacer()
                        // Stacked: two badges side by side squeeze the season name.
                        VStack(alignment: .trailing, spacing: Tokens.Spacing.xs) {
                            ForEach(season.badges, id: \.self) { StatusBadge(state: $0) }
                            if covered && !inLibrary && !tracked && !season.requested { StatusBadge(state: model.request?.state ?? .requested) }
                        }
                    }
                    .padding(Tokens.Spacing.md)
                    .frame(minHeight: Tokens.Size.touchTarget + Tokens.Spacing.md)
                    .background(Tokens.palette.muted, in: .rect(cornerRadius: Tokens.Radius.md))
                    .opacity(covered ? 0.6 : 1)
                    .contentShape(.rect(cornerRadius: Tokens.Radius.md))
                }
                .buttonStyle(.plain)
                .disabled(covered)
                .accessibilityAddTraits(selectedSeasons.contains(season.number) ? .isSelected : [])
            }
        }
    }

    private var allSelected: Bool { !selectable.isEmpty && selectedSeasons.count == selectable.count }

    private func toggle(_ number: Int) {
        if selectedSeasons.contains(number) { selectedSeasons.remove(number) } else { selectedSeasons.insert(number) }
    }

    // MARK: Options

    @ViewBuilder private func optionRows(_ options: RequestOptions) -> some View {
        VStack(spacing: Tokens.Spacing.sm) {
            OptionRow(symbol: "slider.horizontal.3", title: "req.quality_profile") {
                Menu {
                    ForEach(options.profiles) { profile in
                        Button {
                            profileID = profile.id
                        } label: {
                            if profileID == profile.id { Image(systemName: "checkmark") }
                            Text(verbatim: profile.label)
                        }
                    }
                } label: {
                    menuLabel(options.profiles.first { $0.id == profileID }?.label ?? "")
                }
            }
            if model.canChooseFolder, !options.rootFolders.isEmpty {
                OptionRow(symbol: "externaldrive", title: "req.root_folder") {
                    Menu {
                        ForEach(options.rootFolders) { root in
                            Button {
                                folder = root.path
                            } label: {
                                if folder == root.path { Image(systemName: "checkmark") }
                                Text(verbatim: "\(root.path) · \(Self.size(root.freeSpace))")
                            }
                        }
                    } label: {
                        menuLabel(folder ?? options.defaultFolder)
                    }
                }
            }
        }
    }

    /// One line, middle-truncated, with the chevron the system picker would show.
    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: Tokens.Spacing.xs) {
            Text(verbatim: text).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
        }
        .foregroundStyle(Tokens.palette.mutedFg)
    }

    private static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    // MARK: Submit

    private func setDefaults() {
        selectedSeasons = Set(selectable.map(\.number))
        if let options = model.options {
            profileID = options.defaultProfileID
            folder = options.defaultFolder.isEmpty ? options.rootFolders.first?.path : options.defaultFolder
        }
    }

    private func submit() async {
        errorText = nil
        do {
            let seasons = isTV ? selectedSeasons.sorted() : nil
            let record = try await model.submitRequest(
                seasons: seasons,
                profileID: model.options == nil ? nil : profileID,
                folder: model.canChooseFolder ? folder : nil
            )
            onDone(record)
            Task { await PushManager.shared.askAfterFirstRequest() }
        } catch {
            errorText = APIError.from(error).localizedMessage
        }
    }
}

struct OptionRow<Control: View>: View {
    let symbol: String
    let title: LText
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: Tokens.Spacing.md) {
            Image(systemName: symbol).foregroundStyle(Tokens.palette.mutedFg).frame(width: 24)
            Text(title).font(.body).lineLimit(1).fixedSize()
            Spacer(minLength: Tokens.Spacing.md)
            control
        }
        .padding(.horizontal, Tokens.Spacing.md)
        .frame(minHeight: Tokens.Size.touchTarget + Tokens.Spacing.md)
        .background(Tokens.palette.muted, in: .rect(cornerRadius: Tokens.Radius.md))
    }
}
