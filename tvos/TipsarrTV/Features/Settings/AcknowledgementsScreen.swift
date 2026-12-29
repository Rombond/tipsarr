import SwiftUI

struct AcknowledgementsScreen: View {
    private struct Entry: Identifiable {
        var id: String
        var detail: String
    }

    private var entries: [Entry] {
        [
            Entry(id: "AetherEngine", detail: L10n.string("tv.ack.aether", "7.87.0") + " · github.com/superuser404notfound/AetherEngine"),
            Entry(id: "FFmpeg", detail: "LGPL-2.1"),
            Entry(id: "dav1d", detail: "BSD-2-Clause"),
            Entry(id: "libdovi", detail: "MIT · Copyright quietvoid"),
            Entry(id: "Anime4K", detail: "MIT · Copyright (c) 2019-2021 bloc97"),
            // TMDB asks for this exact sentence.
            Entry(id: "TMDB", detail: "This product uses the TMDB API but is not endorsed or certified by TMDB."),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("tv.settings.acknowledgements").font(.title2.weight(.bold)).padding(.bottom, 24)
                ForEach(entries) { entry in
                    // A button only so the remote can move through the list and scroll it.
                    Button {} label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: entry.id).font(.headline)
                            Text(verbatim: entry.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
        .background(Tokens.palette.bg)
    }
}
