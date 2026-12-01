import Foundation
import SwiftData

/// A topic people can follow on the Topics tab.
enum FollowTopic: String, CaseIterable, Identifiable, Codable {
    case elections, economy, climate, migration, energy, tech, health, defence

    var id: String { rawValue }

    var title: String {
        switch self {
        case .elections: String(localized: "Elections")
        case .economy: String(localized: "Economy")
        case .climate: String(localized: "Climate")
        case .migration: String(localized: "Migration")
        case .energy: String(localized: "Energy")
        case .tech: String(localized: "Tech")
        case .health: String(localized: "Health")
        case .defence: String(localized: "Defence")
        }
    }

    /// SF Symbol shown on the chip.
    var symbol: String {
        switch self {
        case .elections: "checkmark.rectangle.stack"
        case .economy: "chart.line.uptrend.xyaxis"
        case .climate: "leaf"
        case .migration: "figure.walk"
        case .energy: "bolt"
        case .tech: "cpu"
        case .health: "heart"
        case .defence: "shield"
        }
    }

    /// Words that mark a headline as being about this topic (English news only for now).
    /// Kept short, because all followed topics are combined into one search
    /// (NewsData allows about 500 characters).
    var keywords: [String] {
        switch self {
        case .elections: ["election", "elections", "vote", "polls"]
        case .economy: ["economy", "inflation", "recession", "interest rates"]
        case .climate: ["climate", "emissions", "net zero"]
        case .migration: ["migration", "migrants", "asylum"]
        case .energy: ["energy", "electricity", "oil", "gas prices"]
        case .tech: ["technology", "tech", "startup", "AI"]
        case .health: ["health", "hospital", "NHS", "vaccine"]
        case .defence: ["defence", "defense", "NATO", "military"]
        }
    }

    /// True if the headline contains one of this topic's words.
    func matches(_ headline: String) -> Bool {
        keywords.contains { headline.localizedCaseInsensitiveContains($0) }
    }
}

/// A topic the person follows, saved on this device with SwiftData.
@Model
final class FollowedTopic {
    /// The topic's raw value, e.g. "climate". Unique, so a topic is only followed once.
    @Attribute(.unique) var topicID: String
    var followedAt: Date

    init(topic: FollowTopic) {
        self.topicID = topic.rawValue
        self.followedAt = .now
    }

    var topic: FollowTopic? {
        FollowTopic(rawValue: topicID)
    }
}
