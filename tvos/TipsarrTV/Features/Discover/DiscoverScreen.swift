import SwiftUI

struct DiscoverScreen: View {
    @Environment(\.tvContext) private var context
    @State private var model = DiscoverModel()

    var body: some View {
        Group {
            if !model.rails.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: TVLayout.sectionSpacing) {
                        ForEach(model.rails) { rail in DiscoverRailView(rail: rail) }
                    }
                    .padding(.vertical, 20)
                }
                .scrollClipDisabled()
                // Rails bring their own side margin, so artwork can run off the screen.
                .ignoresSafeArea(.container, edges: .horizontal)
            } else if let error = model.error {
                MessageView(symbol: "wifi.slash", title: .verbatim(error.localizedMessage)) { Task { await reload() } }
            } else if model.loaded {
                MessageView(symbol: "sparkles", title: "common.no_results") { Task { await reload() } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            if let context { await model.loadIfStale(context.api) }
        }
    }

    private func reload() async {
        if let context { await model.load(context.api) }
    }
}

private struct DiscoverRailView: View {
    let rail: DiscoverRail
    @Environment(\.openRoute) private var openRoute

    var body: some View {
        Rail(title: rail.title) {
            ForEach(rail.entries) { entry in
                PosterTile(title: entry.item.title, subtitle: entry.subtitle, state: RequestMarks.shared.state(of: entry.item),
                           action: { openRoute(.media(entry.item.route)) }) {
                    RemoteImage(path: entry.item.posterPath, size: .w500) { PosterPlaceholder(title: entry.item.title) }
                }
                .task { await rail.loadMore(after: entry) }
            }
        }
    }
}
