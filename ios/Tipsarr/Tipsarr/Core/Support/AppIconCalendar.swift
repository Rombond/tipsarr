import Foundation

/// The icon of the day for the automatic app icon: a themed one on the big days of the phone's region, else none (the standard icon).
/// `icon-calendar.json` is built by `design/icon/build-calendar.mjs`; the Android app reads the same file with the same rules.
struct AppIconCalendar: Decodable, Sendable {
    struct Event: Decodable, Sendable {
        let icon: String
        /// Regions that show it; nil: all of them, except `notIn`.
        let `in`: [String]?
        let notIn: [String]?
        /// First and last day, both included (`yyyy-MM-dd`).
        let dates: [[String]]
    }

    /// By priority: the first one that matches wins.
    let events: [Event]

    static func load() -> AppIconCalendar? {
        guard let url = Bundle.main.url(forResource: "icon-calendar", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppIconCalendar.self, from: data)
    }

    /// The theme id of the day (as in `design/icon/themes`), nil for the standard icon.
    func icon(on date: Date = .now, region: String?) -> String? {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        // ISO dates compare as text.
        let today = "\(year)-\(Self.padded(month))-\(Self.padded(day))"
        let region = region?.uppercased() ?? ""
        return events.first { event in
            event.dates.contains { $0.count == 2 && $0[0] <= today && today <= $0[1] }
                && (event.in?.contains(region) ?? true)
                && !(event.notIn?.contains(region) ?? false)
        }?.icon
    }

    private static func padded(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
}
