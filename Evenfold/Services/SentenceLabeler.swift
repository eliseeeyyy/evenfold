import Foundation
import FoundationModels
import NaturalLanguage
import os

/// "Fact vs opinion": splits text into sentences, then asks Apple Intelligence to label each one.
///
/// 1. `segments(in:)` splits the text with Apple's NaturalLanguage tokenizer.
/// 2. `label(_:onBatch:)` sends the sentences to the model 8 at a time, so each request stays
///    well inside the on-device model's limit. If one batch fails, those sentences simply
///    stay unhighlighted and the next batch carries on.
struct SentenceLabeler {

    /// How many sentences go to the model in one request.
    static let batchSize = 8

    private let logger = Logger(subsystem: "Evenfold", category: "SentenceLabeler")

    // MARK: - 1. Splitting

    /// The text cut into pieces in order: each sentence, plus the spaces and line breaks
    /// between them (which get no label). Joined back together, they're exactly the original text.
    static func segments(in text: String) -> [TextSegment] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text

        var segments: [TextSegment] = []
        var sentenceCount = 0

        /// Adds one piece, skipping empty ones.
        func add(_ piece: Substring, isSentence: Bool) {
            guard !piece.isEmpty else { return }
            segments.append(TextSegment(
                id: segments.count,
                text: String(piece),
                sentenceIndex: isSentence ? sentenceCount : nil
            ))
            if isSentence { sentenceCount += 1 }
        }

        var position = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            // Anything between the last sentence and this one.
            add(text[position..<range.lowerBound], isSentence: false)

            // Split spaces and line breaks off both ends, so only the words get highlighted.
            let token = text[range]
            if let first = token.firstIndex(where: { !$0.isWhitespace }),
               let last = token.lastIndex(where: { !$0.isWhitespace }) {
                add(text[range.lowerBound..<first], isSentence: false)
                add(text[first...last], isSentence: true)
                add(text[text.index(after: last)..<range.upperBound], isSentence: false)
            } else {
                add(token, isSentence: false)
            }
            position = range.upperBound
            return true
        }
        // Anything left after the last sentence.
        add(text[position...], isSentence: false)
        return segments
    }

    // MARK: - 2. Labelling

    /// Labels every sentence, one batch at a time.
    /// - Parameter onBatch: Called after each batch with the new labels, so the screen fills in as it goes.
    func label(_ segments: [TextSegment], onBatch: ([Int: SentenceLabel]) -> Void) async {
        let sentences = segments.filter { $0.sentenceIndex != nil }

        for start in stride(from: 0, to: sentences.count, by: Self.batchSize) {
            let batch = Array(sentences[start..<min(start + Self.batchSize, sentences.count)])
            let batchIndexes = Set(batch.compactMap(\.sentenceIndex))

            // e.g. "[3] The council voted on Monday."
            let prompt = batch
                .map { "[\($0.sentenceIndex ?? 0)] \($0.text)" }
                .joined(separator: "\n")

            do {
                let session = LanguageModelSession(instructions: Self.instructions)
                let result = try await session.respond(to: prompt, generating: SentenceLabelBatch.self).content

                var labels: [Int: SentenceLabel] = [:]
                for item in result.labels {
                    // Ignore numbers that weren't in this batch, and labels we don't know.
                    guard batchIndexes.contains(item.index), let kind = SentenceKind(rawValue: item.label) else { continue }
                    labels[item.index] = SentenceLabel(
                        kind: kind,
                        reason: item.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                onBatch(labels)
            } catch {
                // This batch stays unhighlighted; carry on with the next one.
                logger.notice("Couldn't label sentences \(start)–\(start + batch.count - 1): \(String(describing: error))")
            }
        }
    }

    // MARK: - What the model is told

    private static let instructions = """
        You are the assistant in Evenfold, a news reading app. You label sentences from a piece of text.

        Give every numbered sentence exactly one label:
        - fact: a statement that could be checked, such as an event, a date, a number or a quote.
        - opinion: a judgement, feeling or view, such as "this is a disaster" or "we should act".
        - claim: written as if it were a fact, but the text gives no support for it.
        - neutral: anything else, such as a question or a heading.

        Label each sentence by how it is written, not by whether you agree with it. \
        Be consistent and neutral. For each sentence, give one short reason (under 15 words).
        """
}

// MARK: - The pieces

/// The four labels a sentence can get.
nonisolated enum SentenceKind: String, Codable, CaseIterable {
    case fact, opinion, claim, neutral

    var title: String {
        switch self {
        case .fact: String(localized: "Fact")
        case .opinion: String(localized: "Opinion")
        case .claim: String(localized: "Claim")
        case .neutral: String(localized: "Neutral")
        }
    }
}

/// One piece of the original text: a sentence (with its number) or the space between sentences.
nonisolated struct TextSegment: Identifiable, Hashable {
    let id: Int
    let text: String
    /// The sentence's number, or `nil` for spaces and line breaks between sentences.
    let sentenceIndex: Int?
}

/// The label a sentence got, and why.
nonisolated struct SentenceLabel: Hashable {
    let kind: SentenceKind
    let reason: String
}

// MARK: - What the model fills in

@Generable
nonisolated struct SentenceLabelBatch {
    @Guide(description: "One label for every numbered sentence")
    var labels: [GeneratedSentenceLabel]
}

@Generable
nonisolated struct GeneratedSentenceLabel {
    @Guide(description: "The sentence's number, from the square brackets")
    var index: Int

    @Guide(description: "How the sentence is written", .anyOf(["fact", "opinion", "claim", "neutral"]))
    var label: String

    @Guide(description: "One short, neutral reason for the label, under 15 words")
    var reason: String
}
