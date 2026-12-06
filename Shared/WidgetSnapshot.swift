import Foundation

/// A small summary of Today for the Lock Screen widgets.
///
/// The app and the widget are separate programs, so the app can't hand the widget its data
/// directly. Instead, the app writes this summary as a small JSON file into the App Group
/// (a folder both of them can open), and the widget reads it. The widget never downloads news
/// or uses Apple Intelligence; this file is all it knows.
///
/// This file belongs to both targets (the app and EvenfoldWidgetsExtension), so they always
/// agree on what the file looks like.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// The Daily Fold's article ID, for the link that opens it (evenfold://fold/<id>).
    var dailyFoldID: String
    /// The Daily Fold's neutral headline (from its Fold, or a centrist outlet until it's folded).
    var neutralHeadline: String
    /// e.g. "Politics". `nil` if not known.
    var category: String?
    /// How many different outlets cover the Daily Fold.
    var outletCount: Int
    /// True if left-side and right-side outlets both cover it.
    var hasBothSides: Bool
    /// How many of today's stories were published in the last 30 minutes.
    var newStoriesLast30Min: Int
    /// When the app wrote this snapshot.
    var updatedAt: Date

    // MARK: - Where it's kept

    /// The App Group both the app and the widget belong to (also used by the Share extension).
    static let appGroupID = "group.EvenFold.shared"

    /// The JSON file in the App Group's shared folder.
    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: "widget-snapshot.json")
    }

    /// The last snapshot the app saved, or `nil` if there isn't one yet.
    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Saves the snapshot for the widget. Returns `false` if it couldn't be written.
    @discardableResult
    func save() -> Bool {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    /// True if this says the same as `other` (ignoring when it was written),
    /// so the app doesn't rewrite the file and wake the widget for nothing.
    func hasSameContent(as other: WidgetSnapshot) -> Bool {
        var other = other
        other.updatedAt = updatedAt
        return self == other
    }

    // MARK: - Links

    /// evenfold://fold/<id>: opens this Daily Fold.
    var foldURL: URL {
        let id = dailyFoldID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "evenfold://fold/\(id)") ?? Self.todayURL
    }

    /// evenfold://today: opens the Today tab.
    static let todayURL = URL(string: "evenfold://today")!
}

/// What a link from a widget asks the app to show.
nonisolated enum EvenfoldLink: Equatable, Sendable {
    /// The Today tab.
    case today
    /// A Daily Fold, by article ID.
    case fold(id: String)

    /// Reads evenfold://today and evenfold://fold/<id>. Other links give `nil`.
    init?(url: URL) {
        guard url.scheme == "evenfold" else { return nil }
        switch url.host() {
        case "today":
            self = .today
        case "fold":
            let encoded = url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let id = encoded.removingPercentEncoding, !id.isEmpty else { return nil }
            self = .fold(id: id)
        default:
            return nil
        }
    }
}
