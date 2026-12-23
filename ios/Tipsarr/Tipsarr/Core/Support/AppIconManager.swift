import SwiftUI
import UIKit

/// The app icon: automatic (follows `AppIconCalendar`, the default) or the one the person picked, which never changes by itself.
/// iOS only lets an app change its icon while it is open, and tells the person each time.
@MainActor
@Observable
final class AppIconManager {
    static let shared = AppIconManager()

    private static let automaticKey = "appIconAutomatic"
    private static let eventIconsKey = "appIconEvents"
    /// Saved for an event that keeps the standard icon.
    private static let usual = "usual"

    private(set) var isAutomatic: Bool
    /// nil: the standard icon, which follows the light, dark and tinted looks of the home screen.
    private(set) var current: AppIconChoice?
    /// The icons the person gave to events, by event id; an event without one has its default.
    private var eventIcons: [String: String]

    let calendar = AppIconCalendar.load()
    var region: String? { Locale.current.region?.identifier }

    /// No automatic change during the first session: a new user would get the system's message before seeing the app.
    @ObservationIgnored private let isFirstSession: Bool
    @ObservationIgnored private var isChanging = false

    private init() {
        let icon = UIApplication.shared.alternateIconName
        let saved = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool
        isFirstSession = saved == nil
        eventIcons = UserDefaults.standard.dictionary(forKey: Self.eventIconsKey) as? [String: String] ?? [:]
        // An icon picked before the automatic mode existed stays.
        isAutomatic = saved ?? (icon == nil)
        current = AppIconChoice.allCases.first { $0.iconName == icon }
        if saved == nil { UserDefaults.standard.set(isAutomatic, forKey: Self.automaticKey) }
    }

    /// Follows the calendar if the person left it automatic. A refusal is tried again the next time the app opens.
    func refresh() async {
        guard isAutomatic, !isFirstSession, UIApplication.shared.applicationState == .active else { return }
        try? await apply(iconOfTheDay())
    }

    func setAutomatic(_ on: Bool) async throws {
        save(automatic: on)
        if on { try await apply(iconOfTheDay()) }
    }

    func select(_ choice: AppIconChoice) async throws {
        try await apply(choice)
        save(automatic: false)
    }

    private func save(automatic: Bool) {
        isAutomatic = automatic
        UserDefaults.standard.set(automatic, forKey: Self.automaticKey)
    }

    private func apply(_ choice: AppIconChoice?) async throws {
        guard choice != current, !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        try await UIApplication.shared.setAlternateIconName(choice?.iconName)
        current = choice
    }

    /// The icon an event shows in automatic mode, nil for the standard one.
    func icon(for event: AppIconCalendar.Event) -> AppIconChoice? {
        let id = eventIcons[event.id]
        if id == Self.usual { return nil }
        return id.flatMap(AppIconChoice.init(rawValue:)) ?? event.icons.first.flatMap(AppIconChoice.init(themeID:))
    }

    /// Gives an event its icon (nil: the standard one). The mode does not change; the icon does at once if the event is on.
    func setIcon(_ choice: AppIconChoice?, for event: AppIconCalendar.Event) async throws {
        eventIcons[event.id] = choice?.rawValue ?? Self.usual
        UserDefaults.standard.set(eventIcons, forKey: Self.eventIconsKey)
        if isAutomatic, calendar?.event(region: region)?.id == event.id { try await apply(icon(for: event)) }
    }

    /// nil on an ordinary day.
    private func iconOfTheDay() -> AppIconChoice? {
        calendar?.event(region: region).flatMap { icon(for: $0) }
    }
}
