import Foundation

/// The topic filters shown as chips at the top of Home.
/// The raw value is the category name the news API understands.
enum Topic: String, CaseIterable, Identifiable {
    case all
    case politics
    case business
    case technology
    case science
    case health
    case environment
    case sports
    case world

    var id: String { rawValue }

    /// Text shown on the chip.
    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .politics: String(localized: "Politics")
        case .business: String(localized: "Business")
        case .technology: String(localized: "Tech")
        case .science: String(localized: "Science")
        case .health: String(localized: "Health")
        case .environment: String(localized: "Climate")
        case .sports: String(localized: "Sport")
        case .world: String(localized: "World")
        }
    }

    /// SF Symbol shown next to the text on the chip.
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .politics: "building.columns"
        case .business: "chart.line.uptrend.xyaxis"
        case .technology: "cpu"
        case .science: "atom"
        case .health: "heart"
        case .environment: "leaf"
        case .sports: "figure.run"
        case .world: "globe.europe.africa"
        }
    }
}
