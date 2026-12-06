import Foundation
import NaturalLanguage

/// Prints a "[Facts]" line in DEBUG builds: what was sent to the model for the facts,
/// what it answered, and which facts were kept or rejected (and why).
nonisolated func factsLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print("[Facts] " + message())
    #endif
}

/// Keeps "What everyone agrees on" honest and readable.
/// 1. `cleanDescription` tidies an article's description before the model sees it
///    (no HTML, and cut-off descriptions are left out, so the model never copies a fragment).
/// 2. `problem(with:sources:)` checks one fact the model wrote, and says what's wrong with it.
/// Facts are only ever written by the model; article text is never shown as a fact.
nonisolated enum FactChecker {

    /// The most words a description may have before it's shortened (at a full sentence).
    static let maxDescriptionWords = 45

    // MARK: - Cleaning the input

    /// The description without HTML, shortened at a full sentence if it's long.
    /// `nil` if it's empty or cut off (ending with "…", "..." or in the middle of a word).
    static func cleanDescription(_ text: String?) -> String? {
        guard var text else { return nil }
        // Strip HTML tags and the most common entities.
        text = text.replacing(/<[^>]+>/, with: " ")
        for (entity, character) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&lt;": "<", "&gt;": ">"] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        text = text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !looksCutOff(text) else { return nil }

        // Long descriptions are shortened at the end of a sentence, never in the middle of a word.
        let words = text.split(separator: " ")
        if words.count > maxDescriptionWords {
            let start = words.prefix(maxDescriptionWords).joined(separator: " ")
            guard let lastStop = start.lastIndex(where: { ".!?".contains($0) }) else { return nil }
            text = String(start[...lastStop])
        }
        return text
    }

    /// True if the text stops part-way: "…", "...", or no full stop, question mark,
    /// exclamation mark or closing quote at the end.
    static func looksCutOff(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("…") || trimmed.hasSuffix("...") { return true }
        guard let last = trimmed.last else { return true }
        return !".!?\"”’')".contains(last)
    }

    // MARK: - Checking a fact

    /// Opinion, prediction and loaded words that don't belong in a neutral fact.
    static let bannedPhrases = [
        "would be", "should", "better if", "could be", "might be", "ought to",
        "slammed", "slams", "firmly", "slumped", "slumps", "blasted", "blasts", "lashed out",
        "furious", "outrage", "shocking", "disaster", "chaos", "humiliating", "brutal", "astonishing",
    ]

    /// What's wrong with this fact, or `nil` if it's fine.
    /// - Parameter sources: The articles' own headlines and descriptions (to catch copying).
    static func problem(with fact: String, sources: [String]) -> String? {
        let fact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = fact.first else { return "it's empty" }
        if first.isLowercase || "-–—•".contains(first) {
            return "it starts with a lowercase letter or a dash, so it isn't a complete sentence"
        }
        let words = fact.split(whereSeparator: \.isWhitespace)
        if words.count < 5 { return "it's under 5 words" }
        if looksCutOff(fact) { return "it looks cut off (no full stop at the end)" }
        if !hasVerb(fact) { return "it has no verb, so it isn't a sentence" }
        let lowered = fact.lowercased()
        if let phrase = bannedPhrases.first(where: { lowered.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }) {
            return "it uses an opinion or loaded phrase (\"\(phrase)\")"
        }
        if let copied = copiedRun(in: fact, sources: sources) {
            return "it copies 8 or more words in a row from an article (\"\(copied)\")"
        }
        return nil
    }

    /// True if the language tagger finds a verb. If the tagger can't tell (no data on this
    /// device), the fact is given the benefit of the doubt.
    private static func hasVerb(_ text: String) -> Bool {
        guard NLTagger.availableTagSchemes(for: .word, language: .english).contains(.lexicalClass) else { return true }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitPunctuation, .omitWhitespace]) { tag, _ in
            if tag == .verb { found = true }
            return !found
        }
        return found
    }

    /// The first run of 8 or more words in a row that also appears in one of the sources, or `nil`.
    private static func copiedRun(in fact: String, sources: [String]) -> String? {
        let factWords = simpleWords(fact)
        guard factWords.count >= 8 else { return nil }
        let sourceTexts = sources.map { " " + simpleWords($0).joined(separator: " ") + " " }
        for start in 0...(factWords.count - 8) {
            let run = factWords[start..<start + 8].joined(separator: " ")
            if sourceTexts.contains(where: { $0.contains(" " + run + " ") }) {
                return run
            }
        }
        return nil
    }

    /// Lowercase words without punctuation, so "Reform," and "reform" count as the same word.
    private static func simpleWords(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
            .map(String.init)
    }
}
