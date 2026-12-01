import SwiftUI
import Observation

/// Knows whether the person has Evenfold+.
/// For now it's just a saved on/off switch (a placeholder until the real paywall).
/// In DEBUG builds it can be flipped in Settings with "Pretend I have Evenfold+".
@Observable
final class EntitlementManager {

    /// The one shared copy, used everywhere in the app.
    static let shared = EntitlementManager()

    /// The saved value, kept between launches.
    /// `@ObservationIgnored` because `isPlus` below tells SwiftUI about changes itself.
    @ObservationIgnored
    @AppStorage("hasEvenfoldPlus") private var storedIsPlus = false

    /// True when Evenfold+ features can be used.
    /// Reading it makes a view update when it changes; setting it saves the new value.
    var isPlus: Bool {
        get {
            access(keyPath: \.isPlus)
            return storedIsPlus
        }
        set {
            withMutation(keyPath: \.isPlus) {
                storedIsPlus = newValue
            }
        }
    }
}
