import SwiftUI

/// Order and choice of the Home rows.
struct HomeSettingsScreen: View {
    @Environment(HomeLayoutStore.self) private var store
    @Environment(\.tvContext) private var context
    @State private var libraries: [JFLibrary] = []

    var body: some View {
        @Bindable var store = store
        let rows = store.layout.rows(libraries)
        let shown = rows.filter(store.layout.isShown)
        let hidden = rows.filter { !store.layout.isShown($0) }
        HStack(alignment: .top, spacing: 100) {
            VStack(alignment: .leading, spacing: 24) {
                Text("tv.settings.home").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("tv.home_settings.hint").foregroundStyle(Tokens.palette.mutedFg)
            }
            .frame(width: 560, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Menu {
                        Picker(selection: $store.layout.perLibrary) {
                            Text("tv.home_settings.mixed").tag(false)
                            Text("tv.home_settings.per_library").tag(true)
                        } label: { EmptyView() }
                        .pickerStyle(.inline)
                    } label: {
                        HStack {
                            Text("tv.home_settings.recent")
                            Spacer()
                            Text(choose(store.layout.perLibrary, "tv.home_settings.per_library", "tv.home_settings.mixed")).foregroundStyle(.secondary)
                        }
                    }
                    header("tv.home_settings.shown")
                    ForEach(shown) { row in
                        Menu {
                            if row != shown.first {
                                Button { move(row, -1) } label: { Label("tv.home_settings.up", systemImage: "arrow.up") }
                            }
                            if row != shown.last {
                                Button { move(row, 1) } label: { Label("tv.home_settings.down", systemImage: "arrow.down") }
                            }
                            Button { store.layout.setShown(false, row) } label: { Label("tv.home_settings.hide", systemImage: "eye.slash") }
                        } label: { label(row, "line.3.horizontal") }
                    }
                    if !hidden.isEmpty {
                        header("tv.home_settings.hidden")
                        ForEach(hidden) { row in
                            Button { store.layout.setShown(true, row) } label: { label(row, "plus") }
                        }
                    }
                    Button { store.layout = HomeLayout() } label: { Text("tv.home_settings.reset").frame(maxWidth: .infinity) }
                        .padding(.top, 32)
                }
                .padding(40)
            }
            .frame(width: 960)
            .scrollClipDisabled()
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar(.hidden, for: .tabBar)
        .animation(.easeInOut(duration: Tokens.Motion.normal), value: store.layout)
        .task { libraries = (try? await context?.jellyfin.libraries()) ?? [] }
    }

    private func move(_ row: HomeRow, _ step: Int) { store.layout.move(row, by: step, libraries) }

    private func header(_ title: LText) -> some View {
        Text(title).font(.headline).foregroundStyle(Tokens.palette.mutedFg).padding(.top, 24).accessibilityAddTraits(.isHeader)
    }

    private func label(_ row: HomeRow, _ symbol: String) -> some View {
        HStack {
            Text(row.title).lineLimit(1)
            Spacer()
            Image(systemName: symbol).accessibilityHidden(true)
        }
    }
}
