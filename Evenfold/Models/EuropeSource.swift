import Foundation

/// One English-language news outlet based in a European country, read from `EuropeSources.json`.
/// Used by "How Europe sees it".
nonisolated struct EuropeSource: Codable, Hashable {
    /// The outlet's name as the app shows it, e.g. "The Irish Times".
    let name: String
    /// Where its English articles live, e.g. "irishtimes.com" or "dw.com/en".
    /// An article belongs to this outlet if its web address starts with this.
    let domain: String
    /// Two-letter code of the country the outlet is based in, e.g. "ie".
    let country: String
    /// The domain NewsData knows this outlet by (sometimes different, e.g. "bbc.com" for bbc.co.uk).
    /// `nil` when NewsData doesn't have the outlet, so it's skipped when searching.
    let searchDomain: String?
    /// The outlet's free RSS feed of latest stories. `nil` if it doesn't have one.
    let feed: String?

    /// True if this web address is one of this outlet's articles.
    func owns(_ url: URL) -> Bool {
        // Compare without "https://" and "www.", e.g. "dw.com/en/some-story".
        let host = (url.host() ?? "").replacing("www.", with: "")
        let address = host + url.path()
        return address.hasPrefix(domain)
    }
}

/// Looks up the outlets in `EuropeSources.json`, which ships inside the app.
/// Only reads a file that never changes, so it can be used from any thread.
nonisolated enum EuropeSourceDirectory {

    /// Every outlet in the file, loaded once the first time it's needed.
    static let all: [EuropeSource] = {
        guard let url = Bundle.main.url(forResource: "EuropeSources", withExtension: "json") else {
            assertionFailure("EuropeSources.json is missing from the app.")
            return []
        }
        do {
            return try JSONDecoder().decode([EuropeSource].self, from: Data(contentsOf: url))
        } catch {
            // A typo in the file (e.g. a missing comma) lands here. In debug builds, stop and say so.
            assertionFailure("EuropeSources.json couldn't be read: \(error)")
            return []
        }
    }()

    /// The domains NewsData can search, with no repeats.
    static var searchDomains: [String] {
        var seen = Set<String>()
        return all.compactMap(\.searchDomain).filter { seen.insert($0).inserted }
    }

    /// The outlets with an RSS feed, which are read first (they're free and have no daily limit).
    static var feedSources: [EuropeSource] {
        all.filter { $0.feed != nil }
    }

    /// The countries Evenfold can check (at least one outlet with a feed or in NewsData),
    /// in the order of the file.
    static var countryCodes: [String] {
        var seen = Set<String>()
        return all
            .filter { $0.searchDomain != nil || $0.feed != nil }
            .map(\.country)
            .filter { seen.insert($0).inserted }
    }

    /// The outlet an article came from, worked out from its web address.
    static func outlet(for url: URL) -> EuropeSource? {
        all.first { $0.owns(url) }
    }
}
