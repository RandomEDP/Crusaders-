import Foundation
import Observation

/// The user's dice settings, kept on this phone. "Always roll in the app" skips the "in the app or with real dice?"
/// prompt before every roll (turned on from the prompt itself, and on or off in Settings on the home screen).
@MainActor
@Observable
final class RollSettings {
    static let alwaysInAppKey = "dice.alwaysRollInApp"

    /// The settings the app uses. UI tests get their own, emptied at launch, so one test's choice can't leak into
    /// the next.
    static let shared = RollSettings(defaults: CrusadersApp.isUITesting ? uiTestDefaults() : .standard)

    /// Roll every die in the app without asking.
    var alwaysRollInApp: Bool {
        didSet { defaults.set(alwaysRollInApp, forKey: Self.alwaysInAppKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        alwaysRollInApp = defaults.bool(forKey: Self.alwaysInAppKey)
    }

    private static func uiTestDefaults() -> UserDefaults {
        let name = "com.randomedp.Crusaders.uitests"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
