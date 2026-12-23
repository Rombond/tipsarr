import Foundation

/// The icon of the day for the automatic app icon: a themed one on the big days of the phone's region, else none (the standard icon).
/// `icon-calendar.json` is built by `design/icon/build-calendar.mjs`; the Android app reads the same file with the same rules.
struct AppIconCalendar: Decodable, Sendable {
    struct Event: Decodable, Sendable, Identifiable {
        /// Kept in the person's choices and in the strings (`m.icon.event.<id>`).
        let id: String
        /// Theme ids (as in `design/icon/themes`): the default one, then the suggestions.
        let icons: [String]
        /// Regions that show it; nil: all of them, except `notIn`.
        let `in`: [String]?
        let notIn: [String]?
        /// First and last day, both included (`yyyy-MM-dd`).
        let dates: [[String]]
    }

    struct Upcoming: Sendable, Identifiable {
        let event: Event
        let first: Date
        let last: Date
        var id: String { event.id }
    }

    /// By priority: the first one that matches wins.
    let events: [Event]

    static func load() -> AppIconCalendar? {
        guard let url = Bundle.main.url(forResource: "icon-calendar", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AppIconCalendar.self, from: data)
    }

    /// Now; `-iconDate 2026-10-31` on the command line (debug builds) plays another day.
    static var today: Date {
        #if DEBUG
        if let date = UserDefaults.standard.string(forKey: "iconDate").flatMap(day) { return date }
        #endif
        return .now
    }

    /// The event of the day, nil on an ordinary day (standard icon).
    func event(on date: Date = today, region: String?) -> Event? {
        let today = Self.iso(date)
        return events(in: region).first { $0.dates.contains { $0.count == 2 && $0[0] <= today && today <= $0[1] } }
    }

    /// The region's events with their next dates, soonest first.
    func upcoming(from date: Date = today, region: String?) -> [Upcoming] {
        let today = Self.iso(date)
        return events(in: region).compactMap { event in
            guard let next = event.dates.first(where: { $0.count == 2 && today <= $0[1] }),
                  let first = Self.day(next[0]), let last = Self.day(next[1]) else { return nil }
            return Upcoming(event: event, first: first, last: last)
        }
        .sorted { ($0.first, $0.last) < ($1.first, $1.last) }
    }

    private func events(in region: String?) -> [Event] {
        let region = region?.uppercased() ?? ""
        return events.filter { ($0.in?.contains(region) ?? true) && !($0.notIn?.contains(region) ?? false) }
    }

    /// ISO dates compare as text.
    private static func iso(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let padded = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
        return "\(parts.year ?? 0)-\(padded(parts.month ?? 0))-\(padded(parts.day ?? 0))"
    }

    private static func day(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}
