import SwiftUI
import UIKit

/// The app icon: automatic (follows `AppIconCalendar`, the default) or the one the person picked, which never changes by itself.
/// iOS only lets an app change its icon while it is open, and tells the person each time.
@MainActor
@Observable
final class AppIconManager {
    static let shared = AppIconManager()

    private static let automaticKey = "appIconAutomatic"

    private(set) var isAutomatic: Bool
    /// nil: the standard icon, which follows the light, dark and tinted looks of the home screen.
    private(set) var current: AppIconChoice?

    /// No automatic change during the first session: a new user would get the system's message before seeing the app.
    @ObservationIgnored private let isFirstSession: Bool
    @ObservationIgnored private var isChanging = false

    private init() {
        let icon = UIApplication.shared.alternateIconName
        let saved = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool
        isFirstSession = saved == nil
        // An icon picked before the automatic mode existed stays.
        isAutomatic = saved ?? (icon == nil)
        current = AppIconChoice.allCases.first { $0.iconName == icon }
        if saved == nil { UserDefaults.standard.set(isAutomatic, forKey: Self.automaticKey) }
    }

    /// Follows the calendar if the person left it automatic. A refusal is tried again the next time the app opens.
    func refresh() async {
        guard isAutomatic, !isFirstSession, UIApplication.shared.applicationState == .active else { return }
        try? await apply(Self.iconOfTheDay())
    }

    func setAutomatic(_ on: Bool) async throws {
        save(automatic: on)
        if on { try await apply(Self.iconOfTheDay()) }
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

    /// nil on an ordinary day.
    private static func iconOfTheDay() -> AppIconChoice? {
        guard let id = AppIconCalendar.load()?.icon(region: Locale.current.region?.identifier) else { return nil }
        return AppIconChoice(themeID: id)
    }
}
