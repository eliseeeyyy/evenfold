import Foundation

/// A European country the user can pick.
/// `Codable` lets saved Folds (which include their country) be stored on disk.
nonisolated struct Country: Identifiable, Hashable, Codable {
    /// Two-letter country code, e.g. "de" for Germany. Also used by the news API.
    let code: String
    let name: String
    /// Languages to show news in (two-letter codes, e.g. "de").
    /// This keeps the feed in the country's own language(s).
    let languages: [String]
    /// Roughly the middle of the country, used to place its flag on the map.
    let latitude: Double
    let longitude: Double

    var id: String { code }

    /// Turns the country code into a flag emoji, e.g. "de" → 🇩🇪.
    /// Each letter is shifted into the special "regional indicator" range of Unicode.
    var flag: String {
        code.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127397 + $0.value) }
            .map { String($0) }
            .joined()
    }
}

// `nonisolated`: this is fixed data that's safe to read from anywhere,
// not only from the main thread (e.g. while decoding saved articles).
nonisolated extension Country {
    /// The country shown the very first time the app opens.
    static let defaultCountry = Country(code: "gb", name: "United Kingdom", languages: ["en"], latitude: 53.5, longitude: -1.8)

    /// All European countries supported by the app, sorted A–Z.
    static let europe: [Country] = [
        Country(code: "al", name: "Albania", languages: ["sq"], latitude: 41.15, longitude: 20.17),
        Country(code: "ad", name: "Andorra", languages: ["ca", "es", "fr"], latitude: 42.51, longitude: 1.52),
        Country(code: "at", name: "Austria", languages: ["de"], latitude: 47.52, longitude: 14.55),
        Country(code: "by", name: "Belarus", languages: ["be", "ru"], latitude: 53.71, longitude: 27.95),
        Country(code: "be", name: "Belgium", languages: ["nl", "fr", "de"], latitude: 50.5, longitude: 4.47),
        Country(code: "ba", name: "Bosnia and Herzegovina", languages: ["bs", "hr", "sr"], latitude: 43.92, longitude: 17.68),
        Country(code: "bg", name: "Bulgaria", languages: ["bg"], latitude: 42.73, longitude: 25.49),
        Country(code: "hr", name: "Croatia", languages: ["hr"], latitude: 45.1, longitude: 15.2),
        Country(code: "cy", name: "Cyprus", languages: ["el", "tr", "en"], latitude: 35.13, longitude: 33.43),
        Country(code: "cz", name: "Czechia", languages: ["cs"], latitude: 49.82, longitude: 15.47),
        Country(code: "dk", name: "Denmark", languages: ["da"], latitude: 56.26, longitude: 9.5),
        Country(code: "ee", name: "Estonia", languages: ["et"], latitude: 58.6, longitude: 25.01),
        Country(code: "fi", name: "Finland", languages: ["fi", "sv"], latitude: 62.5, longitude: 26.0),
        Country(code: "fr", name: "France", languages: ["fr"], latitude: 46.6, longitude: 2.4),
        Country(code: "de", name: "Germany", languages: ["de"], latitude: 51.17, longitude: 10.45),
        Country(code: "gr", name: "Greece", languages: ["el"], latitude: 39.3, longitude: 22.0),
        Country(code: "hu", name: "Hungary", languages: ["hu"], latitude: 47.16, longitude: 19.5),
        Country(code: "is", name: "Iceland", languages: ["is"], latitude: 64.96, longitude: -18.7),
        Country(code: "ie", name: "Ireland", languages: ["en", "ga"], latitude: 53.2, longitude: -8.0),
        Country(code: "it", name: "Italy", languages: ["it"], latitude: 42.8, longitude: 12.6),
        Country(code: "lv", name: "Latvia", languages: ["lv"], latitude: 56.88, longitude: 24.6),
        Country(code: "li", name: "Liechtenstein", languages: ["de"], latitude: 47.17, longitude: 9.56),
        Country(code: "lt", name: "Lithuania", languages: ["lt"], latitude: 55.17, longitude: 23.88),
        Country(code: "lu", name: "Luxembourg", languages: ["fr", "de", "lb"], latitude: 49.82, longitude: 6.13),
        Country(code: "mt", name: "Malta", languages: ["en", "mt"], latitude: 35.94, longitude: 14.38),
        Country(code: "md", name: "Moldova", languages: ["ro"], latitude: 47.41, longitude: 28.37),
        Country(code: "mc", name: "Monaco", languages: ["fr"], latitude: 43.74, longitude: 7.42),
        Country(code: "me", name: "Montenegro", languages: ["sr"], latitude: 42.71, longitude: 19.37),
        Country(code: "nl", name: "Netherlands", languages: ["nl"], latitude: 52.13, longitude: 5.29),
        Country(code: "mk", name: "North Macedonia", languages: ["mk"], latitude: 41.61, longitude: 21.75),
        Country(code: "no", name: "Norway", languages: ["no"], latitude: 61.5, longitude: 9.0),
        Country(code: "pl", name: "Poland", languages: ["pl"], latitude: 51.92, longitude: 19.15),
        Country(code: "pt", name: "Portugal", languages: ["pt"], latitude: 39.6, longitude: -8.1),
        Country(code: "ro", name: "Romania", languages: ["ro"], latitude: 45.94, longitude: 24.97),
        Country(code: "sm", name: "San Marino", languages: ["it"], latitude: 43.94, longitude: 12.46),
        Country(code: "rs", name: "Serbia", languages: ["sr"], latitude: 44.02, longitude: 21.01),
        Country(code: "sk", name: "Slovakia", languages: ["sk"], latitude: 48.67, longitude: 19.7),
        Country(code: "si", name: "Slovenia", languages: ["sl"], latitude: 46.15, longitude: 14.99),
        Country(code: "es", name: "Spain", languages: ["es", "ca"], latitude: 40.2, longitude: -3.7),
        Country(code: "se", name: "Sweden", languages: ["sv"], latitude: 62.0, longitude: 15.5),
        Country(code: "ch", name: "Switzerland", languages: ["de", "fr", "it"], latitude: 46.82, longitude: 8.23),
        Country(code: "ua", name: "Ukraine", languages: ["uk"], latitude: 49.0, longitude: 31.2),
        Country(code: "gb", name: "United Kingdom", languages: ["en"], latitude: 53.5, longitude: -1.8),
    ]

    /// All European countries, the ones with the most news coverage first.
    /// Used when searching many countries, so the most useful ones are fetched first
    /// (and fewer API requests are needed).
    static let byNewsPriority: [Country] = {
        let first = ["gb", "de", "fr", "it", "es", "pl", "nl", "be", "se", "at", "pt", "ie", "ch", "dk", "no", "fi", "cz", "gr", "ro", "hu", "ua"]
        let firstCountries = first.map(with(code:))
        let rest = europe.filter { !first.contains($0.code) }
        return firstCountries + rest
    }()

    /// Finds a country by its code, falling back to the default country.
    static func with(code: String) -> Country {
        europe.first { $0.code == code } ?? defaultCountry
    }
}
