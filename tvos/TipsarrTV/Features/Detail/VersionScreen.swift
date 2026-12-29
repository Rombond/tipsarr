import SwiftUI

/// The files of a title, one wide row each: a system menu is too narrow for a file's name.
struct VersionScreen: View {
    var title: String
    var versions: [TitleVersion]
    var current: TitleVersion?
    var choose: (TitleVersion) -> Void

    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("tv.version").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(verbatim: title).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(versions) { version in
                    Button { choose(version) } label: { row(version.source, selected: version.id == current?.id) }
                        .buttonStyle(.card)
                        .focused($focus, equals: version.id)
                        .accessibilityAddTraits(version.id == current?.id ? .isSelected : [])
                }
            }
            .frame(width: 1480, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 80)
        }
        .defaultFocus($focus, current?.id)
        .presentationBackground(.ultraThinMaterial)
    }

    private func row(_ source: JFMediaSource, selected: Bool) -> some View {
        HStack(spacing: 32) {
            Image(systemName: "checkmark").font(.title3.weight(.semibold)).opacity(selected ? 1 : 0).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: source.formatTitle).font(.headline)
                Text(verbatim: FileFacts.data(source)).font(.callout)
                if let name = source.fileName ?? source.name {
                    Text(verbatim: name).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 28)
    }
}
