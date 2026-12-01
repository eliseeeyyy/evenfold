import Foundation

/// Facts about one news outlet, read from `Sources.json`.
nonisolated struct SourceInfo: Codable, Hashable {
    /// The outlet's name as the app shows it, e.g. "The Guardian".
    let name: String
    /// Other names the news feeds use for the same outlet, e.g. "Mail Online" for the Daily Mail.
    var aliases: [String]? = nil
    /// Two-letter country code, e.g. "gb". `nil` if it's not clear.
    var country: String? = nil
    let website: URL
    /// Who owns or publishes it. `nil` until it's been checked.
    var owner: String? = nil
    var founded: Int? = nil
    /// Where the outlet sits politically, according to `leanSource`.
    let lean: Lean
    /// The independent organisation the rating comes from. Empty means "no rating".
    let leanSource: String
    /// A link to that organisation's rating page.
    var leanURL: URL? = nil

    /// True only when there's a lean AND we can say who rated it.
    var hasRating: Bool {
        lean != .unknown && !leanSource.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The country's flag emoji, e.g. "🇬🇧". Works for any two-letter code.
    var flag: String? {
        guard let country, country.count == 2 else { return nil }
        // Each letter A–Z has a matching "regional indicator" symbol; two of them make a flag.
        let symbols = country.uppercased().unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }
        return String(String.UnicodeScalarView(symbols))
    }
}

/// The five steps of the lean scale, from left to right, plus "unknown".
nonisolated enum Lean: String, Codable, CaseIterable {
    case left
    case centreLeft = "centre-left"
    case centre
    case centreRight = "centre-right"
    case right
    case unknown

    /// The five rated steps, in order along the scale.
    static let scale: [Lean] = [.left, .centreLeft, .centre, .centreRight, .right]

    /// Where this lean sits on the scale (0 = left, 4 = right), or `nil` for unknown.
    var position: Int? {
        Self.scale.firstIndex(of: self)
    }

    var title: String {
        switch self {
        case .left: String(localized: "Left")
        case .centreLeft: String(localized: "Centre-left")
        case .centre: String(localized: "Centre")
        case .centreRight: String(localized: "Centre-right")
        case .right: String(localized: "Right")
        case .unknown: String(localized: "Unknown")
        }
    }
}

/// Looks up outlets in `Sources.json`, which ships inside the app.
enum SourceDirectory {

    /// Every outlet in the file, loaded once the first time it's needed.
    static let all: [SourceInfo] = {
        guard let url = Bundle.main.url(forResource: "Sources", withExtension: "json") else {
            assertionFailure("Sources.json is missing from the app.")
            return []
        }
        do {
            return try JSONDecoder().decode([SourceInfo].self, from: Data(contentsOf: url))
        } catch {
            // A typo in the file (e.g. a missing comma) lands here. In debug builds, stop and say so.
            assertionFailure("Sources.json couldn't be read: \(error)")
            return []
        }
    }()

    /// The outlet with this name (or one of its other names), ignoring capitals and accents.
    static func info(for name: String) -> SourceInfo? {
        all.first { info in
            ([info.name] + (info.aliases ?? [])).contains {
                $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
    }
}
