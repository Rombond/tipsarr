import Foundation

/// The icon of the day for the automatic app icon: a holiday of the phone's region, else the season.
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
    /// First day (`MM-dd`) and icon of each season in the northern hemisphere, in the year's order.
    let seasons: [[String]]
    let southern: [String]

    static func load() -> AppIconCalendar? {
        guard let url = Bundle.main.url(forResource: "icon-calendar", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppIconCalendar.self, from: data)
    }

    /// The theme id of the day (as in `design/icon/themes`).
    func icon(on date: Date = .now, region: String?) -> String? {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        let monthDay = "\(Self.padded(month, 2))-\(Self.padded(day, 2))"
        let today = "\(Self.padded(year, 4))-\(monthDay)"
        let region = region?.uppercased() ?? ""

        // ISO dates compare as text.
        let event = events.first { event in
            event.dates.contains { $0.count == 2 && $0[0] <= today && today <= $0[1] }
                && (event.in?.contains(region) ?? true)
                && !(event.notIn?.contains(region) ?? false)
        }
        if let event { return event.icon }

        guard !seasons.isEmpty else { return nil }
        // Before the first one of the year it is still the last one, winter.
        let index = seasons.lastIndex { $0[0] <= monthDay } ?? seasons.count - 1
        return seasons[(index + (southern.contains(region) ? 2 : 0)) % seasons.count].last
    }

    private static func padded(_ value: Int, _ length: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, length - text.count)) + text
    }
}
