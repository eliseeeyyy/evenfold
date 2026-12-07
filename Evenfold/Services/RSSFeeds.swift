import Foundation

/// A free RSS news feed from one outlet.
nonisolated struct RSSFeed: Sendable, Decodable {
    /// What kind of stories a feed has, which decides where it's used.
    enum Kind: String, Sendable, Decodable {
        /// Only home news about the country (e.g. "BBC News – UK"). Used for headlines.
        case home
        /// Home and world news mixed, but each story's link or category says which section
        /// it's from, so world stories can be filtered out. Used for headlines and searches.
        case mixed
        /// Home and world news mixed, with no way to tell them apart.
        /// Only used for searches (finding other coverage), never for a country's headlines.
        case searchOnly
    }

    /// Where the outlet sits politically, as listed in `RSSFeeds.json` (checked by hand).
    enum Lean: String, Sendable, Decodable {
        case left, centreLeft, centre, centreRight, right, unknown

        /// The three groups the Today list takes turns between (plus "unknown").
        enum Group: String, CaseIterable, Sendable {
            case leftSide, centre, rightSide, unknown
        }

        /// left + centreLeft → left side; centreRight + right → right side.
        var group: Group {
            switch self {
            case .left, .centreLeft: .leftSide
            case .centre: .centre
            case .centreRight, .right: .rightSide
            case .unknown: .unknown
            }
        }
    }

    let outlet: String
    let url: URL
    let kind: Kind
    let lean: Lean
    /// Other names the same outlet goes by, e.g. "Mail Online" for "Daily Mail".
    /// Older Folds (made from NewsData) use these names, so they still get the outlet's lean.
    let aliases: [String]
    /// The language the feed is written in, as a two-letter code, e.g. "en", "de", "fr".
    let language: String
    /// `false` for feeds that are listed but not used yet (the native-language outlets, kept
    /// ready for "How Europe sees it"). The app leaves them out when it reads the file.
    let enabled: Bool

    init(outlet: String, url: URL, kind: Kind, lean: Lean = .unknown, aliases: [String] = [],
         language: String = "en", enabled: Bool = true) {
        self.outlet = outlet
        self.url = url
        self.kind = kind
        self.lean = lean
        self.aliases = aliases
        self.language = language
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case outlet, url, kind, lean, aliases, language, enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        outlet = try container.decode(String.self, forKey: .outlet)
        url = try container.decode(URL.self, forKey: .url)
        kind = try container.decode(Kind.self, forKey: .kind)
        // A feed without a "lean" (or with a typo in it) counts as "unknown".
        lean = (try? container.decodeIfPresent(Lean.self, forKey: .lean)) ?? .unknown
        aliases = (try? container.decodeIfPresent([String].self, forKey: .aliases)) ?? []
        // A feed without these counts as English and in use.
        language = (try? container.decodeIfPresent(String.self, forKey: .language)) ?? "en"
        enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
}

/// The free RSS news feeds Evenfold reads, listed in `RSSFeeds.json`.
/// - Every country (the UK too) gets its Today headlines, Search and Topics from these feeds
///   (see `CombinedNewsService`).
/// - The Europe-wide feeds (Euronews, Politico Europe…) are used to find other coverage of a story,
///   and their stories that mention a country (see `countryWords`) join that country's headlines.
/// They need no API key and have no daily limit. The ones in use are English-language outlets
/// based in the country. To add an outlet, add a line to `RSSFeeds.json`: its name, its feed address,
/// its language ("en", "de"…), whether it's in use ("enabled"), its kind,
/// its lean (left / centreLeft / centre / centreRight / right / unknown),
/// and any other names it goes by ("aliases").
/// Feeds with `"enabled": false` are skipped entirely, as if they weren't in the file.
nonisolated enum RSSFeeds {

    /// The shape of `RSSFeeds.json`.
    private struct File: Decodable {
        let countries: [String: [RSSFeed]]
        let europeWide: [RSSFeed]
        let countryWords: [String: [String]]?
        /// The native-language feeds, which the app doesn't read: kept only for their outlets' leans.
        var otherLanguages: [RSSFeed] = []

        private enum CodingKeys: String, CodingKey {
            case countries, europeWide, countryWords
        }
    }

    /// The file, read once the first time it's needed.
    private static let file: File = {
        guard let url = Bundle.main.url(forResource: "RSSFeeds", withExtension: "json") else {
            assertionFailure("RSSFeeds.json is missing from the app.")
            return File(countries: [:], europeWide: [], countryWords: nil)
        }
        do {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            // Leave out the feeds that aren't in use (enabled = false), and the native-language ones:
            // only the server reads those (for "How Europe sees it"); the app's own feeds stay English.
            let inUse = { (feed: RSSFeed) in feed.enabled && feed.language == "en" }
            return File(
                countries: file.countries.mapValues { feeds in feeds.filter(inUse) },
                europeWide: file.europeWide.filter(inUse),
                countryWords: file.countryWords,
                otherLanguages: file.countries.values.flatMap { $0 }.filter { $0.enabled && $0.language != "en" }
            )
        } catch {
            // A typo in the file (e.g. a missing comma) lands here. In debug builds, stop and say so.
            assertionFailure("RSSFeeds.json couldn't be read: \(error)")
            return File(countries: [:], europeWide: [], countryWords: nil)
        }
    }()

    /// Feeds by country code, e.g. "de". Countries not listed have no feeds yet ("Coming soon").
    static var byCountry: [String: [RSSFeed]] {
        file.countries
    }

    /// Europe-wide feeds: used to find other coverage of a story, and (filtered) in each country's headlines.
    static var europeWide: [RSSFeed] {
        file.europeWide
    }

    /// Each outlet's lean, by its name and aliases in lowercase (e.g. "mail online" → right).
    /// All of an outlet's feeds should have the same lean; if they don't, the first one listed counts.
    private static let leanByOutlet: [String: RSSFeed.Lean] = {
        var leans: [String: RSSFeed.Lean] = [:]
        for feed in file.countries.values.flatMap({ $0 }) + file.europeWide + file.otherLanguages {
            for name in [feed.outlet] + feed.aliases where leans[name.lowercased()] == nil {
                leans[name.lowercased()] = feed.lean
            }
        }
        return leans
    }()

    /// The lean of an outlet, matching its name or an alias, ignoring capitals
    /// (unknown for outlets that aren't in the file).
    static func lean(of outlet: String) -> RSSFeed.Lean {
        leanByOutlet[outlet.trimmingCharacters(in: .whitespaces).lowercased()] ?? .unknown
    }

    /// True if these outlets include the left side (left or centreLeft) AND the right side
    /// (centreRight or right): only then does a Fold have a real Side A and Side B.
    static func haveBothSides(_ outlets: [String]) -> Bool {
        let groups = Set(outlets.map { lean(of: $0).group })
        return groups.contains(.leftSide) && groups.contains(.rightSide)
    }

    /// Words that show a story is about a country, e.g. ["Germany", "German", "Berlin"].
    /// A Europe-wide story only joins a country's headlines if its headline has one of them.
    static func words(for countryCode: String) -> [String] {
        file.countryWords?[countryCode] ?? []
    }

    /// True if Evenfold has news for this country: the UK (NewsData) or any country with feeds.
    static func hasNews(for countryCode: String) -> Bool {
        countryCode == "gb" || !(byCountry[countryCode] ?? []).isEmpty
    }

    /// Words that outlets use for their world-news section, in links (e.g. "/world/")
    /// or categories (e.g. "International"). Compared as whole words.
    static let worldSectionWords: Set<String> = [
        "world", "world-news", "worldnews", "international", "global", "us-news", "us-content",
        "europe", "africa", "asia", "americas", "middle-east", "australia-news",
    ]
}
