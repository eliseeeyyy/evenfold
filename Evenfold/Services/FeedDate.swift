import Foundation

/// Reads the publish dates that news feeds write, in the many styles they use, e.g.
/// - RSS: "Fri, 27 Nov 2026 09:30:00 GMT", "Fri, 27 Nov 2026 09:30:00 +0100", "Tue,01 Dec 2026 06:46:16 +0100"
/// - Atom and others: "2026-11-27T09:30:00Z", "2026-11-27T09:30:00.123+01:00"
/// - Dates without a time zone: "2026-11-27 09:30:00", "1 December 2026 - 13:40"
///
/// Time zones written in the date are respected ("+0100", "GMT", "BST", "CET"…).
/// A date with no time zone is the outlet's local time, so it's read in the time zone
/// of the outlet's country (e.g. Amsterdam time for a Dutch outlet).
nonisolated enum FeedDate {

    /// Styles that include a time zone. Made once (making a reader is slow); reading is safe on any thread.
    private static let zonedFormatters: [DateFormatter] = [
        // RSS (RFC 822 / 1123) and its common variations.
        "EEE, dd MMM yyyy HH:mm:ss Z",      // Fri, 27 Nov 2026 09:30:00 +0100
        "EEE, dd MMM yyyy HH:mm:ss zzz",    // Fri, 27 Nov 2026 09:30:00 GMT
        "EEE, d MMM yyyy HH:mm:ss Z",       // Fri, 7 Nov 2026 09:30:00 +0100
        "EEE, d MMM yyyy HH:mm:ss zzz",     // Fri, 7 Nov 2026 09:30:00 GMT
        "EEE, dd MMM yyyy HH:mm:ss X",      // Fri, 27 Nov 2026 06:39:02 Z
        "EEE, dd MMM yyyy HH:mm Z",         // no seconds
        "EEE, dd MMM yyyy HH:mm zzz",
        "dd MMM yyyy HH:mm:ss Z",           // no day name
        "dd MMM yyyy HH:mm:ss zzz",
        "d MMM yyyy HH:mm:ss Z",
        "EEEE, dd MMM yyyy HH:mm:ss Z",     // full day name
        "EEE, dd MMMM yyyy HH:mm:ss Z",     // full month name
        "yyyy-MM-dd HH:mm:ss Z",
    ].map { makeFormatter($0, timeZone: nil) }

    /// Styles with no time zone in them: read in the outlet country's time zone.
    private static let unzonedFormats = [
        "yyyy-MM-dd HH:mm:ss",              // 2026-11-27 09:30:00
        "yyyy-MM-dd'T'HH:mm:ss",            // 2026-11-27T09:30:00
        "d MMMM yyyy - HH:mm",              // 1 December 2026 - 13:40 (NL Times)
        "d MMMM yyyy HH:mm",
        "EEE, dd MMM yyyy HH:mm:ss",        // RSS date missing its time zone
    ]

    /// ISO 8601 with and without fractions of a second, e.g. "2026-11-27T09:30:00.123+01:00".
    private static let isoFormatters: [ISO8601DateFormatter] = {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let withFractions = ISO8601DateFormatter()
        withFractions.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [plain, withFractions]
    }()

    /// The local time zone of each country Evenfold has feeds for.
    private static let countryTimeZones: [String: String] = [
        "gb": "Europe/London", "ie": "Europe/Dublin", "de": "Europe/Berlin", "fr": "Europe/Paris",
        "it": "Europe/Rome", "es": "Europe/Madrid", "pl": "Europe/Warsaw", "nl": "Europe/Amsterdam",
        "se": "Europe/Stockholm", "dk": "Europe/Copenhagen", "at": "Europe/Vienna", "ch": "Europe/Zurich",
        "pt": "Europe/Lisbon", "hu": "Europe/Budapest", "cz": "Europe/Prague", "fi": "Europe/Helsinki",
        "ua": "Europe/Kyiv", "be": "Europe/Brussels", "no": "Europe/Oslo", "gr": "Europe/Athens",
        "hr": "Europe/Zagreb", "sk": "Europe/Bratislava", "si": "Europe/Ljubljana", "lv": "Europe/Riga",
        "ee": "Europe/Tallinn", "lt": "Europe/Vilnius", "lu": "Europe/Luxembourg", "mt": "Europe/Malta",
        "cy": "Asia/Nicosia", "rs": "Europe/Belgrade", "is": "Atlantic/Reykjavik", "al": "Europe/Tirane",
        "ba": "Europe/Sarajevo",
    ]

    /// The date in the text, or `nil` if it isn't a date in any style we know.
    /// - Parameter countryCode: The outlet's country, for dates written without a time zone.
    static func parse(_ text: String, countryCode: String? = nil) -> Date? {
        // Tidy the text: extra spaces, a missing space after the day's comma ("Tue,01 Dec"),
        // and "UT" (an old way of writing UTC) that the readers don't know.
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(/\s+/, with: " ")
            .replacing(/,(\S)/) { match in ", \(match.1)" }
        guard !cleaned.isEmpty else { return nil }
        if cleaned.hasSuffix(" UT") { cleaned += "C" }

        for formatter in isoFormatters {
            if let date = formatter.date(from: cleaned) { return date }
        }
        for formatter in zonedFormatters {
            if let date = formatter.date(from: cleaned) { return date }
        }
        // No time zone in the text: it's the outlet's local time (UTC if the country isn't known).
        let zone = countryCode.flatMap { countryTimeZones[$0] }.flatMap(TimeZone.init(identifier:)) ?? .gmt
        for format in unzonedFormats {
            if let date = makeFormatter(format, timeZone: zone).date(from: cleaned) { return date }
        }
        return nil
    }

    private static func makeFormatter(_ format: String, timeZone: TimeZone?) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone ?? .gmt
        formatter.dateFormat = format
        return formatter
    }
}
