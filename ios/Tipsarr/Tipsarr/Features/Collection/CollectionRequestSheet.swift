import SwiftUI

/// "Request the missing movies" of a collection: tick the parts, then one normal request per part
/// (same rights, limit and approval rules as a single request).
struct CollectionRequestSheet: View {
    let collection: CollectionDetail
    /// The missing parts when the sheet opened: the screen reloads behind the sheet, the sheet keeps its own list.
    let parts: [CollectionPart]
    /// Called after the server answered, so the screen reloads behind the sheet.
    var onRequested: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appContext) private var context
    @Environment(ToastCenter.self) private var toast

    /// Released parts start ticked from the snapshot: init runs once per open, so the first frame is right.
    @State private var picked: Set<Int>
    @State private var options: RequestOptions?
    @State private var quota: QuotaWindow?
    @State private var profileID: Int?
    @State private var folder: String?
    @State private var busy = false
    @State private var errorText: String?
    /// Set when the server refused some parts: the form gives way to the list of reasons.
    @State private var skipped: [CollectionSkip]?
    @State private var formHeight: CGFloat = 460
    @State private var actionsHeight: CGFloat = 100
    /// The sheet's bottom safe area (iPhone home indicator): the buttons need less padding above it.
    @State private var bottomInset: CGFloat = 0

    init(collection: CollectionDetail, parts: [CollectionPart], onRequested: @escaping () async -> Void) {
        self.collection = collection
        self.parts = parts
        self.onRequested = onRequested
        _picked = State(initialValue: Set(parts.filter(\.isReleased).map(\.id)))
    }

    private var allPicked: Bool { !parts.isEmpty && picked.count == parts.count }

    /// What is left of the movie request limit; nil when there is no limit.
    private var quotaText: String? {
        guard let q = quota, q.limit > 0 else { return nil }
        if q.restricted {
            return L10n.string("req.quota_none", q.resetsAt?.formatted(date: .abbreviated, time: .omitted) ?? "")
        }
        let left = q.remaining ?? 0
        return Plural.text("req.quota_movie", count: left, [String(left), String(q.days)])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                if let skipped {
                    skippedSection(skipped)
                } else {
                    header
                    if let quotaText { Text(verbatim: quotaText).font(.footnote.weight(.medium)) }
                    partsSection
                    if let options { optionRows(options) }
                    if let errorText { Banner(kind: .error, title: LText.verbatim(errorText)) }
                }
            }
            .padding(Tokens.Spacing.xl)
            .padding(.top, Tokens.Spacing.md)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { formHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Pinned under the form, like the single-request sheet: Submit / Close stay on screen, the form scrolls above.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actions
                .padding(.horizontal, Tokens.Spacing.xl)
                // Breathing room above the buttons: the scrolled rows must not touch the submit button.
                .padding(.top, Tokens.Spacing.sm)
                .padding(.bottom, bottomInset > 0 ? Tokens.Spacing.sm : Tokens.Spacing.xl)
                .background(Tokens.palette.bg)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { actionsHeight = $0 }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.bottom }) { bottomInset = $0 }
        .fittedSheetDetents(formHeight + actionsHeight, pinnedFooter: true)
        .task { await prepare() }
    }

    /// On open: the options and the quota are read (failures stay silent, like the web); the ticks come from init.
    private func prepare() async {
        guard let context else { return }
        async let loadedOptions = try? context.api.requestOptions(.movie)
        async let loadedQuota = try? context.api.myQuota()
        if let options = await loadedOptions {
            self.options = options
            profileID = options.defaultProfileID
            folder = options.defaultFolder.isEmpty ? options.rootFolders.first?.path : options.defaultFolder
        }
        if let quota = await loadedQuota { self.quota = quota.window(.movie) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
            Text(verbatim: L10n.string("collection.dialog_title", collection.name)).font(.title3.weight(.semibold))
            Text("collection.dialog_desc").font(.subheadline).foregroundStyle(Tokens.palette.mutedFg)
        }
    }

    // MARK: Parts

    private var partsSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            HStack {
                // One line on both sides: the header must keep its height when the toggle label grows.
                Text("collection.movies").font(.headline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Button {
                    picked = allPicked ? [] : Set(parts.map(\.id))
                } label: {
                    Text(choose(allPicked, "req.select_none", "req.select_all")).lineLimit(1)
                }
                .font(.subheadline)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(parts.isEmpty)
            }
            ForEach(parts) { part in
                partRow(part)
            }
        }
    }

    private func partRow(_ part: CollectionPart) -> some View {
        let isPicked = picked.contains(part.id)
        return Button { toggle(part.id) } label: {
            HStack(spacing: Tokens.Spacing.md) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(Tokens.palette.fg)
                RemoteImage(path: part.item.posterPath, size: .w92) {
                    Image(systemName: "film").foregroundStyle(Tokens.palette.mutedFg)
                }
                .frame(width: 32, height: 32 * Tokens.Size.posterRatio)
                .background(Tokens.palette.muted)
                .clipShape(.rect(cornerRadius: Tokens.Radius.sm))
                Text(verbatim: part.item.title).font(.body.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(verbatim: part.isReleased ? (part.item.releaseYear ?? "") : L10n.string("collection.unreleased"))
                    .font(.footnote)
                    .foregroundStyle(Tokens.palette.mutedFg)
            }
            .padding(Tokens.Spacing.md)
            .frame(minHeight: Tokens.Size.touchTarget + Tokens.Spacing.md)
            .background(Tokens.palette.muted, in: .rect(cornerRadius: Tokens.Radius.md))
            .contentShape(.rect(cornerRadius: Tokens.Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func toggle(_ id: Int) {
        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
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
            if context?.canChooseFolder == true, !options.rootFolders.isEmpty {
                OptionRow(symbol: "externaldrive", title: "req.root_folder") {
                    Menu {
                        ForEach(options.rootFolders) { root in
                            Button {
                                folder = root.path
                            } label: {
                                if folder == root.path { Image(systemName: "checkmark") }
                                Text(verbatim: "\(root.path) · \(root.freeSpace.formatted(.byteCount(style: .file)))")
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

    // MARK: Skipped

    /// The server answered but refused some parts: say why, and keep the sheet open until it is closed.
    private func skippedSection(_ skipped: [CollectionSkip]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            Text("collection.skipped_title").font(.title3.weight(.semibold))
            ForEach(skipped) { skip in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: skip.title.isEmpty ? String(skip.tmdbId) : skip.title)
                        .font(.body.weight(.medium))
                    Text(verbatim: Self.reason(skip))
                        .font(.footnote)
                        .foregroundStyle(Tokens.palette.mutedFg)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Tokens.Spacing.md)
                .background(Tokens.palette.muted, in: .rect(cornerRadius: Tokens.Radius.md))
            }
        }
    }

    /// The code translated like any API error, the server message when the code is unknown.
    private static func reason(_ skip: CollectionSkip) -> String {
        APIError.http(status: 0, code: skip.code, detail: skip.message).localizedMessage
    }

    // MARK: Submit

    private var actions: some View {
        VStack(spacing: Tokens.Spacing.sm) {
            if skipped != nil {
                Button("collection.close") { dismiss() }
                    .buttonStyle(.tipsarr(.tonal, fullWidth: true))
            } else {
                Button { Task { await submit() } } label: {
                    Label {
                        if busy { Text("media.requesting") } else { Text(verbatim: Plural.text("collection.request_n", count: picked.count)) }
                    } icon: { Image(systemName: "plus") }
                }
                .buttonStyle(.tipsarr(.primary, fullWidth: true))
                .disabled(busy || picked.isEmpty)
                Button("common.cancel") { dismiss() }
                    .buttonStyle(.tipsarr(.tonal, fullWidth: true))
            }
        }
    }

    private func submit() async {
        guard let context else { return }
        // Never send an empty list: the server reads it as "every released missing part".
        let ids = parts.filter { picked.contains($0.id) }.map(\.item.tmdbId)
        guard !ids.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            // Only what differs from the instance default; nil leaves the server's choice in place.
            let sendProfile = options?.defaultProfileID != profileID ? profileID : nil
            let sendFolder = context.canChooseFolder && options?.defaultFolder != folder ? folder : nil
            let result = try await context.api.requestCollection(id: collection.id, tmdbIds: ids, profileID: sendProfile, folder: sendFolder)
            if result.requestedCount > 0 {
                toast.show(Plural.text("collection.toast_requested", count: result.requestedCount))
                Task { await PushManager.shared.askAfterFirstRequest() }
            } else {
                toast.show(L10n.string("collection.toast_none"), kind: .error)
            }
            await onRequested()
            if result.skipped.isEmpty {
                dismiss()
            } else {
                skipped = result.skipped
            }
        } catch {
            errorText = APIError.from(error).localizedMessage
        }
    }
}