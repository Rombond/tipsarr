import Observation
import SwiftUI

/// Badges changed by this Apple TV since a list was loaded, so posters follow without a reload (and without losing focus).
@MainActor @Observable
final class RequestMarks {
    static let shared = RequestMarks()
    private var changed: [String: RequestState?] = [:]

    func set(_ state: RequestState?, type: MediaType, tmdbId: Int) { changed["\(type.rawValue)-\(tmdbId)"] = .some(state) }
    func reset() { changed = [:] }

    func state(of item: MediaItem) -> RequestState? {
        if let state = changed[item.id] { state } else { item.state }
    }
}

enum TimeText {
    /// "12:34" or "1:02:03".
    static func position(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    /// "1h 27m".
    static func runtime(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    /// A TMDB date (`yyyy-MM-dd`) written out.
    static func date(_ text: String) -> String? {
        (try? Date(text, strategy: .iso8601.year().month().day()))?.formatted(date: .long, time: .omitted)
    }
}

/// A few lines of a long text; a press shows all of it.
struct ExpandableText: View {
    var title: String
    var text: String
    var lines: Int
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Text(verbatim: text)
                .font(.callout)
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 1000, alignment: .leading)
        }
        .buttonStyle(QuietTextStyle())
        .fullScreenCover(isPresented: $open) { FullTextScreen(title: title, text: text) }
    }
}

/// The system lights a plate as large as the text; here only a small "Read more" says that it has the focus.
private struct QuietTextStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration) }

    private struct Content: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                configuration.label.opacity(isFocused ? 1 : 0.85)
                Text("person.read_more").font(.caption.weight(.semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 20).padding(.vertical, 6)
                    .background(.white, in: .capsule)
                    .opacity(isFocused ? 1 : 0)
            }
            .animation(.easeOut(duration: Tokens.Motion.fast), value: isFocused)
        }
    }
}

struct FullTextScreen: View {
    var title: String
    var text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(verbatim: title).font(.title2.weight(.bold))
                // One focus stop per paragraph, so the remote can scroll a long biography.
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(verbatim: paragraph).font(.body).focusable()
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
        }
        .background(Tokens.palette.bg.ignoresSafeArea())
    }

    private var paragraphs: [String] {
        text.split(separator: "\n").map(String.init).flatMap { line -> [String] in
            var chunks = [""]
            line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, _ in
                if chunks[chunks.count - 1].count > 500 { chunks.append("") }
                chunks[chunks.count - 1] += sentence ?? ""
            }
            return chunks.filter { !$0.isEmpty }
        }
    }
}

/// Watched or not, in words: a check mark alone does not say what it does.
struct WatchedButton: View {
    var watched: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text(choose(watched, "library.watched", "tv.mark_watched")) } icon: { Image(systemName: watched ? "eye.fill" : "eye") }
        }
        .accessibilityLabel(Text(choose(watched, "tv.mark_unwatched", "tv.mark_watched")))
    }
}

/// The file behind a title, at the very bottom of its page.
struct FileFacts: View {
    var source: JFMediaSource

    private var facts: String {
        let audio = source.mediaStreams?.filter { $0.type == "Audio" }.compactMap { $0.codec?.uppercased() } ?? []
        var parts: [String?] = [source.size.map { $0.formatted(.byteCount(style: .file)) }, source.video?.codec?.uppercased()]
        var seen = Set<String>()
        parts += audio.filter { seen.insert($0).inserted }
        return (parts.compactMap { $0 } + source.badges).joined(separator: " · ")
    }

    var body: some View {
        if let name = source.fileName ?? source.name {
            VStack(alignment: .leading, spacing: 6) {
                Text("tv.detail.file").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(verbatim: name).font(.callout)
                Text(verbatim: facts).font(.caption).foregroundStyle(Tokens.palette.mutedFg)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TVLayout.edge)
            // The focus is what scrolls on Apple TV.
            .focusable()
        }
    }
}
