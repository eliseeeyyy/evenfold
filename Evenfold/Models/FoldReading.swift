import Foundation
import SwiftData

/// An answer to "Where do you stand?" on a Fold card.
enum Take: String, CaseIterable, Codable, Identifiable {
    case left
    case between
    case right
    case notSure

    var id: String { rawValue }

    /// Text on the buttons and in the chart.
    var title: String {
        switch self {
        case .left: String(localized: "Left")
        case .between: String(localized: "Somewhere between")
        case .right: String(localized: "Right")
        case .notSure: String(localized: "Not sure")
        }
    }

    /// A shorter version for the chart's axis, where space is tight.
    var shortTitle: String {
        switch self {
        case .left: String(localized: "Left")
        case .between: String(localized: "Between")
        case .right: String(localized: "Right")
        case .notSure: String(localized: "Not sure")
        }
    }
}

/// One Fold the person read, saved on this device with SwiftData.
/// Nothing here is ever sent anywhere.
@Model
final class FoldReading {
    /// The `FoldStory` this is about. Unique, so each Fold is saved only once.
    @Attribute(.unique) var storyID: String
    var headline: String
    /// When the Fold was first unfolded.
    var readAt: Date
    /// Whether the person looked at each side.
    var viewedLeft: Bool
    var viewedRight: Bool
    /// The answer to "Where do you stand?", saved as text (e.g. "between").
    /// `nil` until the person answers.
    var takeValue: String?

    init(storyID: String, headline: String, readAt: Date = .now) {
        self.storyID = storyID
        self.headline = headline
        self.readAt = readAt
        self.viewedLeft = false
        self.viewedRight = false
        self.takeValue = nil
    }

    /// The answer as a `Take`, or `nil` if there isn't one yet.
    var take: Take? {
        get { takeValue.flatMap(Take.init(rawValue:)) }
        set { takeValue = newValue?.rawValue }
    }

    /// True if both Left and Right were unfolded.
    var viewedBothSides: Bool {
        viewedLeft && viewedRight
    }
}
