import Foundation
import FoundationModels
import os

/// Does all the Apple Intelligence work for Folds.
///
/// It's an `actor`, which means its work runs away from the main thread:
/// the app keeps scrolling smoothly while the model is writing.
///
/// Speed tricks:
/// - **Prewarm:** a session is loaded into memory before it's needed (at app launch,
///   and again after each Fold), so the next Fold starts faster.
/// - **Streaming:** when someone is watching (they tapped Unfold), the Fold is sent
///   bit by bit as it's written, so the Facts and Sides appear progressively.
/// - **Short answers:** at most 3 facts, 1–2 sentences per side, and 3 word pairs.
actor FoldGenerator {

    /// The one shared generator.
    static let shared = FoldGenerator()

    /// A session that's already loaded and ready, so the next Fold doesn't wait for the model.
    private var readySession: LanguageModelSession?

    /// The most articles sent to the model per story, to keep the input (and the wait) short.
    static let maxArticlesPerStory = 4
    /// Headlines are cut to this many characters (a few feeds send very long ones).
    static let maxHeadlineLength = 200

    private let logger = Logger(subsystem: "Evenfold", category: "FoldGenerator")

    // MARK: - Prewarm

    /// Loads the model into memory ahead of time. Called when the app launches.
    func prewarm() {
        guard SystemLanguageModel.default.isAvailable, readySession == nil else { return }
        let session = LanguageModelSession(instructions: Self.instructions)
        // Every prompt starts the same way, so the model can prepare that part too.
        session.prewarm(promptPrefix: Prompt(Self.promptStart))
        readySession = session
    }

    /// Uses the ready session if there is one, otherwise makes a new one.
    /// Each Fold gets a fresh session, so earlier stories don't fill up the model's memory.
    private func takeSession() -> LanguageModelSession {
        let session = readySession ?? LanguageModelSession(instructions: Self.instructions)
        readySession = nil
        return session
    }

    // MARK: - Writing a Fold

    /// Asks the model to write a Fold for these articles.
    /// - Parameters:
    ///   - withSides: `false` when the outlets don't include both a left-side and a right-side
    ///     outlet. Then only the parts that are shown are written (headline, In short, facts and
    ///     hard words), not a Side A / Side B, which is quicker. The sides come back empty.
    ///   - onPartial: Called with the Fold-so-far as it's written (streaming).
    ///     Pass `nil` for background work: Apple recommends not streaming in the background.
    func generate(
        from articles: [Article],
        withSides: Bool = true,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> GeneratedFold {
        let start = ContinuousClock.now
        let prompt = Self.prompt(for: articles) + (withSides ? "" : "\n\n" + Self.factsOnlyNote)
        foldLog("Input to the model: \(prompt.count) characters from \(articles.count) articles\(withSides ? "" : " (facts only, no sides)")")
        factsLog("Input to the model:\n\(prompt)")
        var path = "guided generation"

        let generated: GeneratedFold
        do {
            foldLog("Generation started (\(onPartial == nil ? "background" : "streaming"))")
            let session = takeSession()
            if withSides {
                generated = try await respond(session, prompt, GeneratedFold.self, onPartial: onPartial, preview: FoldPreview.init)
            } else {
                generated = GeneratedFold(factsOnly: try await respond(session, prompt, GeneratedFacts.self, onPartial: onPartial, preview: FoldPreview.init))
            }
        } catch {
            // Apple's default safety filter often blocks news about crime, war or scandals.
            // Try once more in the mode Apple provides for summarising news.
            foldLog("Generation failed: \(String(reflecting: error))")
            foldLog("Trying again in news mode (permissive guardrails)")
            logger.notice("Guided generation failed (\(String(describing: error))). Trying news mode.")
            do {
                generated = try await generateInNewsMode(prompt: prompt, withSides: withSides)
                path = "news mode (after the default safety filter blocked it)"
            } catch {
                foldLog("News mode failed too: \(String(reflecting: error))")
                throw error
            }
        }
        foldLog("Generation finished: \"\(generated.neutralHeadline)\"")
        factsLog("Model's facts (\(path)): \(generated.facts)")

        // Get a session ready for the next Fold while the person reads this one.
        prewarm()

        #if DEBUG
        // How long this Fold took, so you can see in Xcode's console whether it's getting faster.
        let duration = ContinuousClock.now - start
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        logger.notice("⏱ Fold generated in \(String(format: "%.1f", seconds)) s (\(onPartial == nil ? "background" : "streamed")).")
        #endif

        return generated
    }

    /// Asks the session to fill in one `@Generable` type, streaming it to the screen if someone is watching.
    private func respond<Answer: Generable>(
        _ session: LanguageModelSession,
        _ prompt: String,
        _ type: Answer.Type,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?,
        preview: (Answer.PartiallyGenerated) -> FoldPreview
    ) async throws -> Answer {
        guard let onPartial else {
            return try await session.respond(to: prompt, generating: type).content
        }
        // Streaming: each "snapshot" is the Fold-so-far, with more filled in each time.
        let stream = session.streamResponse(to: prompt, generating: type)
        for try await snapshot in stream {
            // Hand the Fold-so-far to the main thread, which updates the screen.
            await onPartial(preview(snapshot.content))
        }
        return try await stream.collect().content
    }

    /// The second try, for stories the default safety filter blocked.
    ///
    /// `permissiveContentTransformations` is Apple's setting for summarising sensitive text
    /// such as news. It only works when the model answers with plain text, so we ask for
    /// the same fields written as JSON and decode them into `GeneratedFold` ourselves.
    private func generateInNewsMode(prompt: String, withSides: Bool) async throws -> GeneratedFold {
        let newsModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: newsModel, instructions: Self.instructions)
        let reply = try await session.respond(to: prompt + "\n\n" + (withSides ? Self.jsonFormat : Self.jsonFactsFormat)).content

        // The model sometimes wraps the JSON in extra text, so keep only the part in { }.
        guard
            let start = reply.firstIndex(of: "{"),
            let end = reply.lastIndex(of: "}"),
            let data = String(reply[start...end]).data(using: .utf8)
        else {
            // No JSON usually means the model politely refused ("Sorry, I can't help…").
            logger.notice("News mode gave no JSON. Reply: \(reply.prefix(120))")
            throw FoldError.couldNotAnalyse(detail: "News mode reply had no JSON: \(reply.prefix(200))")
        }
        let fixed = Self.addingMissingInShort(to: data)
        return withSides
            ? try JSONDecoder().decode(GeneratedFold.self, from: fixed)
            : GeneratedFold(factsOnly: try JSONDecoder().decode(GeneratedFacts.self, from: fixed))
    }

    /// News mode sometimes leaves "inShort" or "hardTerms" out of its JSON, or writes the extras
    /// in a different shape (e.g. hard words as {"word": "meaning"} or as plain words).
    /// Rather than losing the whole Fold, fix what can be fixed and drop the rest
    /// (an empty sentence or list is simply not shown).
    private static func addingMissingInShort(to data: Data) -> Data {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return data }
        if !(object["inShort"] is String) { object["inShort"] = "" }
        object["hardTerms"] = tidiedHardTerms(object["hardTerms"])
        // Word pairs are optional: keep only the ones in the right shape.
        if let pairs = object["wordPairs"] {
            object["wordPairs"] = (pairs as? [Any] ?? []).compactMap { pair -> [String: String]? in
                guard let pair = pair as? [String: Any],
                      let left = pair["leftWords"] as? String, let right = pair["rightWords"] as? String else { return nil }
                return ["leftWords": left, "rightWords": right]
            }
        }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? data
    }

    /// Hard words as a list of {"word": …, "meaning": …}, whatever shape the model wrote them in.
    private static func tidiedHardTerms(_ value: Any?) -> [[String: String]] {
        // {"coalition": "a group of parties…"} → one term per entry.
        if let dictionary = value as? [String: Any] {
            return dictionary.compactMap { word, meaning in
                (meaning as? String).map { ["word": word, "meaning": $0] }
            }
        }
        // A list: keep entries that have both a word and a meaning; plain words have no meaning, so they're dropped.
        return (value as? [Any] ?? []).compactMap { entry in
            guard let entry = entry as? [String: Any],
                  let word = entry["word"] as? String, let meaning = entry["meaning"] as? String else { return nil }
            return ["word": word, "meaning": meaning]
        }
    }

    // MARK: - Checking the facts

    /// The facts that pass `FactChecker`, ready to show. Facts that fail are sent back to the model
    /// once, with the reason. Returns an empty list if fewer than 2 good facts are left
    /// (the Fold then shows only "In short").
    func checkedFacts(_ facts: [String], articles: [Article]) async -> [String] {
        let sources = articles.flatMap { [$0.title, $0.summary ?? ""] }
        var good: [String] = []
        var rejected: [(fact: String, reason: String)] = []
        for fact in facts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !fact.isEmpty {
            if let reason = FactChecker.problem(with: fact, sources: sources) {
                rejected.append((fact, reason))
            } else {
                good.append(fact)
            }
        }
        rejected.forEach { factsLog("Rejected \"\($0.fact)\": \($0.reason)") }

        // Something was wrong: ask the model once more, saying what and why.
        if !rejected.isEmpty {
            let reasons = rejected.map { "- \"\($0.fact)\": \($0.reason)" }.joined(separator: "\n")
            let prompt = Self.prompt(for: articles) + """


                These facts were rejected:
                \(reasons)

                Write 2 to 4 facts again, following the rules for facts. Each must be a complete sentence \
                under 20 words, in your own words, with no opinion or loaded words.
                """
            let rewritten = await rewriteFacts(prompt: prompt)
            factsLog("Model's facts (asked again): \(rewritten)")
            for fact in rewritten.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !fact.isEmpty && !good.contains(fact) {
                if let reason = FactChecker.problem(with: fact, sources: sources) {
                    factsLog("Rejected again \"\(fact)\": \(reason)")
                } else {
                    good.append(fact)
                }
            }
        }

        let shown = good.count >= 2 ? Array(good.prefix(4)) : []
        factsLog(shown.isEmpty ? "Fewer than 2 good facts: the facts section is hidden" : "Showing \(shown.count) facts: \(shown)")
        return shown
    }

    /// Asks the model for the facts only. Tries news mode if the default safety filter blocks it.
    private func rewriteFacts(prompt: String) async -> [String] {
        do {
            let session = LanguageModelSession(instructions: Self.instructions)
            return try await session.respond(to: prompt, generating: RewrittenFacts.self).content.facts
        } catch {
            factsLog("Asking again failed (\(error)), trying news mode")
        }
        do {
            let newsModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: newsModel, instructions: Self.instructions)
            let reply = try await session.respond(to: prompt + "\n\nReply with only JSON in exactly this shape: {\"facts\": [\"fact 1\", \"fact 2\"]}").content
            guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"),
                  let data = String(reply[start...end]).data(using: .utf8) else { return [] }
            return (try JSONDecoder().decode(RewrittenFacts.self, from: data)).facts
        } catch {
            factsLog("News mode failed too (\(error))")
            return []
        }
    }

    // MARK: - What the model is told

    /// How every prompt starts (also used to prewarm the model).
    private static let promptStart = "Here are articles from different outlets about the same news event. Write a neutral Fold for it."

    /// The text sent to the model: just outlet names, headlines and short descriptions.
    private static func prompt(for articles: [Article]) -> String {
        let articleTexts = articles.map { article in
            var text = "Outlet: \(article.sourceName)\nHeadline: \(String(article.title.prefix(maxHeadlineLength)))"
            // Only a clean, complete description: cut-off ones are left out, so the model
            // never sees (or copies) a fragment like "Jenrick firmly told L".
            if let description = FactChecker.cleanDescription(article.summary) {
                text += "\nDescription: \(description)"
            }
            return text
        }
        return promptStart + "\n\n" + articleTexts.joined(separator: "\n\n")
    }

    /// The rules the model follows for every story.
    /// The first sentence gives the model its role: Apple recommends this so the model
    /// understands that sensitive news topics are expected here, which reduces blocking.
    private static let instructions = """
        You are the news briefing assistant in Evenfold, a news app. You summarise real news reports, \
        which can involve sensitive topics such as crime, war, abuse or political scandals, \
        in a calm and factual way.

        You turn several news articles about the same event into a short, neutral briefing.

        Rules:
        - Be strictly neutral. Never say or hint which side is right.
        - The neutral headline describes what happened in plain, neutral words, under 12 words. \
        No loaded or emotional words, no predictions, and no claims made by only one side. \
        Never copy an outlet's headline.
        - Use only the information in the articles provided. Never invent facts, names, quotes or numbers.
        - Facts: write 2 to 4 facts. Each fact is one complete, standalone sentence under 20 words, \
        in plain neutral words of your own. Never copy wording from any outlet.
        - Only include things that can be checked: who said or did what, and when. \
        Prefer facts reported by at least 2 different outlets.
        - No opinions, predictions, or claims about what "would be better". \
        No loaded words such as "slumped", "firmly" or "slammed".
        - If someone made a claim, write it as "X said that…".
        - The Left side describes how the more left-leaning or progressive outlets frame the story. \
        The Right side describes how the more right-leaning or conservative outlets frame it. \
        Describe each side in 1 or 2 sentences, fairly and in the same calm tone.
        - If an outlet's leaning is unclear, place it by how its own article frames the story.
        - Put each outlet on one side only. Only use outlet names that appear in the articles.
        - Always write in English.

        Words they used:
        - Find up to 3 pairs where the Left and Right outlets use different words for the same thing, \
        for example "reform" and "cuts".
        - Copy each word or short phrase exactly as it appears in that side's headlines or descriptions. \
        Never invent or reword them. If there are no clear pairs, leave the list empty.

        What's missing:
        - For each side, you may name one fact from your facts list that this side's outlets do not mention.
        - Copy the fact exactly from the facts list. If nothing is clearly missing, leave it empty. Never force one.
        """

    /// Tells the model the exact JSON shape to reply with in news mode.
    /// The keys match the `GeneratedFold` and `GeneratedSide` properties.
    private static let jsonFormat = """
        Reply with only JSON in exactly this shape, and nothing else:
        {
          "isSameEvent": true,
          "neutralHeadline": "what happened, in plain neutral words, under 12 words",
          "inShort": "one neutral sentence under 25 words, using only facts from the articles",
          "hardTerms": [{"word": "a hard word copied from the text", "meaning": "one neutral sentence"}],
          "category": "one of: Politics, Economy, Society, Climate, Health, Justice, World, Technology, Sport, Culture",
          "facts": ["2 to 4 complete neutral sentences in your own words, each under 20 words"],
          "leftSide": {"label": "short label", "summary": "one or two sentences", "sourceNames": ["outlet name"], "missingFact": "a fact from the facts list, or empty"},
          "rightSide": {"label": "short label", "summary": "one or two sentences", "sourceNames": ["outlet name"], "missingFact": "a fact from the facts list, or empty"},
          "wordPairs": [{"leftWords": "word the left uses", "rightWords": "word the right uses for the same thing"}]
        }
        """

    /// Added to the prompt when the story has no left-side and right-side outlets to compare.
    private static let factsOnlyNote = """
        These outlets don't cover the story from both sides, so don't describe sides. \
        Write only the neutral headline, In short, the facts and the hard words.
        """

    /// The JSON shape for news mode when no sides are written.
    private static let jsonFactsFormat = """
        Reply with only JSON in exactly this shape, and nothing else:
        {
          "isSameEvent": true,
          "neutralHeadline": "what happened, in plain neutral words, under 12 words",
          "inShort": "one neutral sentence under 25 words, using only facts from the articles",
          "category": "one of: Politics, Economy, Society, Climate, Health, Justice, World, Technology, Sport, Culture",
          "facts": ["2 to 4 complete neutral sentences in your own words, each under 20 words"],
          "hardTerms": [{"word": "a hard word copied from the text", "meaning": "one neutral sentence"}]
        }
        """
}

// MARK: - What the model fills in

// `@Generable` tells the model to answer by filling in these exact fields,
// instead of writing free text we'd have to pick apart.
// The `@Guide` descriptions explain each field to the model.
// Fields are filled in from top to bottom, so facts come before the sides
// (which is also the order they appear on screen while streaming).
// They're also `Codable`, so the JSON reply from "news mode" can be decoded into them.

@Generable
nonisolated struct GeneratedFold: Codable {
    // Asked first, so the model checks this before writing anything else.
    @Guide(description: "True only if every article is about the same news event")
    var isSameEvent: Bool

    @Guide(description: "What happened, in plain neutral words, under 12 words. No loaded words, no predictions, no claims from one side. Never an outlet's own headline")
    var neutralHeadline: String

    @Guide(description: "One neutral sentence under 25 words that sums up the story, using only the facts in the articles")
    var inShort: String

    @Guide(
        description: "The topic of the story",
        .anyOf(["Politics", "Economy", "Society", "Climate", "Health", "Justice", "World", "Technology", "Sport", "Culture"])
    )
    var category: String

    @Guide(description: "2 to 4 facts. Each is one complete, neutral sentence under 20 words, in your own words (never copied from an outlet): who said or did what, and when. No opinions or predictions. Write claims as \"X said that…\"", .minimumCount(2), .maximumCount(4))
    var facts: [String]

    @Guide(description: "How the more left-leaning outlets frame the story")
    var leftSide: GeneratedSide

    @Guide(description: "How the more right-leaning outlets frame the story")
    var rightSide: GeneratedSide

    // Optional, so the model can leave it out when there are no clear pairs.
    @Guide(
        description: "Up to 3 pairs of words the left and right outlets use for the same thing, copied exactly from their headlines or descriptions",
        .maximumCount(3)
    )
    var wordPairs: [GeneratedWordPair]?

    // Last, so it doesn't slow down the parts that appear first while streaming.
    @Guide(
        description: "Up to 4 words or short phrases from the headline, facts or sides that a 15-year-old might not know, for example \"coalition\" or \"referendum\", each with a one-sentence neutral meaning. Only pick terms that appear in the text",
        .maximumCount(4)
    )
    var hardTerms: [Term]
}

extension GeneratedFold {
    /// A Fold with no sides (see `GeneratedFacts`): the sides are left empty and aren't shown.
    init(factsOnly facts: GeneratedFacts) {
        let noSide = GeneratedSide(label: "", summary: "", sourceNames: [], missingFact: nil)
        self.init(
            isSameEvent: facts.isSameEvent,
            neutralHeadline: facts.neutralHeadline,
            inShort: facts.inShort,
            category: facts.category,
            facts: facts.facts,
            leftSide: noSide,
            rightSide: noSide,
            wordPairs: nil,
            hardTerms: facts.hardTerms
        )
    }
}

/// The same as `GeneratedFold` without Side A and Side B, for stories whose outlets don't
/// include both a left-side and a right-side outlet. The model writes only what's shown.
@Generable
nonisolated struct GeneratedFacts: Codable {
    @Guide(description: "True only if every article is about the same news event")
    var isSameEvent: Bool

    @Guide(description: "What happened, in plain neutral words, under 12 words. No loaded words, no predictions, no claims from one side. Never an outlet's own headline")
    var neutralHeadline: String

    @Guide(description: "One neutral sentence under 25 words that sums up the story, using only the facts in the articles")
    var inShort: String

    @Guide(
        description: "The topic of the story",
        .anyOf(["Politics", "Economy", "Society", "Climate", "Health", "Justice", "World", "Technology", "Sport", "Culture"])
    )
    var category: String

    @Guide(description: "2 to 4 facts. Each is one complete, neutral sentence under 20 words, in your own words (never copied from an outlet): who said or did what, and when. No opinions or predictions. Write claims as \"X said that…\"", .minimumCount(2), .maximumCount(4))
    var facts: [String]

    @Guide(
        description: "Up to 4 words or short phrases from the headline or facts that a 15-year-old might not know, each with a one-sentence neutral meaning. Only pick terms that appear in the text",
        .maximumCount(4)
    )
    var hardTerms: [Term]
}

/// Just the facts, for asking the model again after some were rejected.
@Generable
nonisolated struct RewrittenFacts: Codable {
    @Guide(description: "2 to 4 facts. Each is one complete, neutral sentence under 20 words, in your own words (never copied from an outlet): who said or did what, and when. No opinions or predictions. Write claims as \"X said that…\"", .minimumCount(2), .maximumCount(4))
    var facts: [String]
}

/// A word from a Fold that a 15-year-old might not know, with its meaning.
/// Used both by the model (it fills these in) and by the saved `FoldStory`.
@Generable
nonisolated struct Term: Codable, Hashable {
    @Guide(description: "The word or short phrase, copied exactly as it appears in the text")
    var word: String

    @Guide(description: "One short, neutral sentence explaining what it means, simple enough for a 15-year-old")
    var meaning: String
}

@Generable
nonisolated struct GeneratedSide: Codable {
    @Guide(description: "A short neutral label for this side's framing, e.g. \"Centre-left view\" or \"Focus on costs\"")
    var label: String

    @Guide(description: "One or two sentences describing how these outlets frame the story")
    var summary: String

    @Guide(description: "Names of the outlets in this group, copied exactly from the articles", .minimumCount(1))
    var sourceNames: [String]

    // Optional, so the model can leave it out when nothing is clearly missing.
    @Guide(description: "One fact copied from the facts list that these outlets do not mention, or empty if none is clear")
    var missingFact: String?
}

@Generable
nonisolated struct GeneratedWordPair: Codable {
    @Guide(description: "The word or short phrase the left-leaning outlets use, copied exactly")
    var leftWords: String

    @Guide(description: "The word or short phrase the right-leaning outlets use for the same thing, copied exactly")
    var rightWords: String
}

// MARK: - The Fold-so-far, while streaming

/// A Fold while Apple Intelligence is still writing it. Parts fill in as they arrive,
/// so the screen can show the Facts and Sides progressively.
nonisolated struct FoldPreview: Equatable, Sendable {
    var headline: String?
    var facts: [String] = []
    var leftLabel: String?
    var leftSummary: String?
    var rightLabel: String?
    var rightSummary: String?

    /// Copies what's been written so far out of the model's partial answer.
    init(_ partial: GeneratedFold.PartiallyGenerated) {
        headline = partial.neutralHeadline
        facts = partial.facts ?? []
        leftLabel = partial.leftSide?.label
        leftSummary = partial.leftSide?.summary
        rightLabel = partial.rightSide?.label
        rightSummary = partial.rightSide?.summary
    }

    /// The same, for a Fold without sides.
    init(_ partial: GeneratedFacts.PartiallyGenerated) {
        headline = partial.neutralHeadline
        facts = partial.facts ?? []
    }
}
