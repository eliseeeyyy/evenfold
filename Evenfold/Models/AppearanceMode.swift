import SwiftUI

/// The appearance options in Settings.
/// The raw value (a String) is what gets saved between launches.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    /// Text shown in the Settings picker.
    var title: String {
        switch self {
        case .dark: String(localized: "Dark")
        case .light: String(localized: "Light")
        case .system: String(localized: "System")
        }
    }

    /// The colour scheme to apply. `nil` means "follow the iPhone's setting".
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}
