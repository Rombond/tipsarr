import SwiftUI

/// The movies of a collection (saga): what the library holds, what is asked, what can still be requested.
struct CollectionScreen: View {
    let route: CollectionRoute
    @Environment(\.appContext) private var context
    @Environment(\.liveUpdates) private var live
    @Environment(ToastCenter.self) private var toast

    @State private var collection: CollectionDetail?
    @State private var error: APIError?
    /// The sheet's input: a snapshot taken when the button is tapped, so the reload behind it can neither
    /// empty the list nor recreate the sheet.
    @State private var requestSheet: RequestSheetItem?
    /// Debounced reload after a live request / availability event (a whole saga sends a burst: one reload).
    @State private var reloadTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let collection {
                content(collection)
            } else if let error {
                ErrorState(error: error) { await load() }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Tokens.palette.bg)
        .navigationTitle(Text(verbatim: route.name))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: live?.requestsTick) { scheduleReload() }
        .onDisappear { reloadTask?.cancel(); reloadTask = nil }
        .sheet(item: $requestSheet) { item in
            CollectionRequestSheet(collection: item.collection, parts: item.parts) {
                await load(silent: true)
            }
            .environment(toast)
            .tipsarrSheet(detents: nil)
        }
    }

    /// `silent`: a live reload keeps what is on screen, even when it fails (the screen is still usable).
    private func load(silent: Bool = false) async {
        guard let context else { return }
        do {
            collection = try await context.api.collection(id: route.id)
            error = nil
        } catch {
            if !silent { self.error = APIError.from(error) }
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await load(silent: true)
        }
    }

    private func content(_ collection: CollectionDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(collection)
                VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                    if let overview = collection.overview, !overview.isEmpty {
                        Text(verbatim: overview).font(.callout).lineSpacing(3)
                    }
                    moviesSection(collection)
                }
                .padding(Tokens.Spacing.lg)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// The backdrop with the collection name over it; the gradient keeps the name readable without a backdrop.
    private func header(_ collection: CollectionDetail) -> some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(path: collection.backdropPath, size: .w1280) {
                Tokens.palette.muted
            }
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .clipped()
            .allowsHitTesting(false)
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            Text(verbatim: collection.name)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, Tokens.Spacing.lg)
                .padding(.bottom, Tokens.Spacing.lg)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
    }

    private func moviesSection(_ collection: CollectionDetail) -> some View {
        let missing = collection.missingParts
        return VStack(alignment: .leading, spacing: Tokens.Spacing.md) {
            // Side by side only while title, counts and button label stay on one line; otherwise (French, large
            // Dynamic Type) the button takes its own full-width row below.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Tokens.Spacing.md) {
                    titlesAndCounts(collection)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    requestButton(collection: collection, parts: missing)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: Tokens.Spacing.sm) {
                    titlesAndCounts(collection)
                    requestButton(collection: collection, parts: missing, fullWidth: true)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: Tokens.Spacing.md, alignment: .top)], spacing: Tokens.Spacing.lg) {
                ForEach(collection.parts) { part in
                    MediaLink(route: part.item.route, requestable: part.item.state == nil) {
                        PosterCard(item: part.item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func titlesAndCounts(_ collection: CollectionDetail) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("collection.movies").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(verbatim: counts(collection)).font(.footnote).foregroundStyle(Tokens.palette.mutedFg)
        }
    }

    @ViewBuilder
    private func requestButton(collection: CollectionDetail, parts: [CollectionPart], fullWidth: Bool = false) -> some View {
        if context?.profile.mayRequest(.movie) == true, !parts.isEmpty {
            Button {
                requestSheet = RequestSheetItem(collection: collection, parts: parts)
            } label: {
                Label {
                    Text(verbatim: Plural.text("collection.request_missing", count: parts.count))
                } icon: {
                    Image(systemName: "plus")
                }
            }
            .buttonStyle(.tipsarr(.primary, fullWidth: fullWidth, compact: true))
        }
    }

    /// "3 in the library · 1 requested · 2 missing", each part pluralised like the web.
    private func counts(_ collection: CollectionDetail) -> String {
        [
            Plural.text("collection.count_available", count: collection.availableCount),
            Plural.text("collection.count_requested", count: collection.requestedCount),
            Plural.text("collection.count_missing", count: collection.missingParts.count),
        ].joined(separator: " · ")
    }
}

/// The request sheet's input: a fresh identity per open, so a reload behind the sheet cannot recreate it.
private struct RequestSheetItem: Identifiable {
    let id = UUID()
    let collection: CollectionDetail
    let parts: [CollectionPart]
}