import Foundation
import NaturalLanguage

/// Works out which language a piece of text is written in, using Apple's on-device NaturalLanguage framework.
enum LanguageDetector {

    /// The language of the text, e.g. German, or `nil` if it can't tell.
    static func language(of text: String) -> Locale.Language? {
        guard let language = NLLanguageRecognizer.dominantLanguage(for: text), language != .undetermined else {
            return nil
        }
        return Locale.Language(identifier: language.rawValue)
    }

    /// The most common language across several texts, e.g. all the headlines in a feed.
    static func mainLanguage(of texts: [String]) -> Locale.Language? {
        let codes = texts.compactMap { language(of: $0)?.languageCode?.identifier }
        // Count how often each language appears and pick the biggest.
        let counts = Dictionary(codes.map { ($0, 1) }, uniquingKeysWith: +)
        guard let mostCommon = counts.max(by: { $0.value < $1.value })?.key else {
            return nil
        }
        return Locale.Language(identifier: mostCommon)
    }

    /// True if the text is in a different language from the person's reading language
    /// (chosen in Settings), so it should be translated.
    static func needsTranslation(_ language: Locale.Language?) -> Bool {
        guard let code = language?.languageCode?.identifier else { return false }
        return code != ReadingLanguage.code
    }
}
