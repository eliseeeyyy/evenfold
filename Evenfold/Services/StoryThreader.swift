import Foundation
import FoundationModels
import SwiftData
import os

/// Links Folds about the same ongoing story into one `StoryThread`, and writes
/// the Deep dive's "Catch up in 60 seconds" and "How the sides have moved".
///
/// How a new Fold is linked (right after it's saved):
/// 1. Look at Folds saved in the last 30 days.
/// 2. Keep the 10 that share the most key words with the new Fold (at least 2), one per thread.
/// 3. One that shares lots of key words is clearly the same story: it's joined straight away.
/// 4. Otherwise ask Apple Intelligence: "Is this the same ongoing story? yes/no", one candidate at a time.
///    (If its safety filter blocks the question, as it often does for news, it's asked again in
///    Apple's news mode.) The first "yes" joins that Fold's thread. No "yes" starts a new thread.
/// 5. When a thread reaches 3 Folds it becomes a Deep dive, and gets a short title (e.g. "Rent Cap Law").
struct StoryThreader {

    /// How far back to look for earlier Folds of the same story.
    static let lookBackDays = 30
    /// The most earlier Folds to ask Apple Intelligence about, to keep it quick.
    static let maxCandidates = 10
    /// Two Folds need at least this many shared key words to be worth asking about.
    static let minimumSharedWords = 2
    /// Two Folds sharing at least this many key words are clearly the same story (no need to ask).
    static let clearlySameWords = 5

    private let logger = Logger(subsystem: "Evenfold", category: "StoryThreader")

    private var context: ModelContext {
        AppDatabase.container.mainContext
    }

    // MARK: - One at a time

    /// The link job that's running now. Each new job waits for it, so Folds are linked
    /// in order and a Fold can join a thread that was started a moment ago.
    private static var lastJob: Task<Void, Never>?

    /// Links a just-saved Fold in the background.
    static func enqueue(_ story: FoldStory) {
        let previousJob = lastJob
        lastJob = Task {
            await previousJob?.value
            await StoryThreader().link(story)
        }
    }

    // MARK: - Linking

    /// Gives a saved Fold a thread: an existing one if it's the same ongoing story, otherwise a new one.
    func link(_ story: FoldStory) async {
        guard let saved = savedFold(id: story.id), saved.threadID == nil else { return }

        // Steps 1–4: find the same ongoing story, if there is one.
        let found = candidates(for: story)
        foldLog("Deep dives: \"\(story.headline)\" has \(found.count) possible earlier Folds")
        for candidate in found {
            let change: String?
            if candidate.shared >= Self.clearlySameWords {
                // Step 3: clearly the same story.
                foldLog("Deep dives: \(candidate.shared) shared words with \"\(candidate.story.headline)\": same story")
                change = nil
            } else {
                // Step 4: ask Apple Intelligence.
                guard SystemLanguageModel.default.isAvailable,
                      let answer = await sameStoryCheck(newer: story, older: candidate.story) else { continue }
                foldLog("Deep dives: same story as \"\(candidate.story.headline)\"? \(answer.isSameStory ? "yes" : "no")")
                guard answer.isSameStory else { continue }
                change = answer.whatChanged.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            // The earlier Fold might not have a thread yet (e.g. saved before this feature).
            let threadID = candidate.saved.threadID ?? startThread(for: candidate.saved, story: candidate.story)
            saved.join(thread: threadID, changeSummary: (change?.isEmpty ?? true) ? story.facts.first : change)
            thread(id: threadID)?.updatedAt = .now
            save()
            logger.notice("Linked \"\(story.headline)\" to an ongoing story.")
            foldLog("Deep dives: linked \"\(story.headline)\" to an existing thread (\(folds(in: threadID).count) Folds now)")
            await nameThreadIfNeeded(threadID)
            return
        }

        // Step 4: nothing matched, so this Fold starts its own thread.
        _ = startThread(for: saved, story: story)
        save()
        foldLog("Deep dives: \"\(story.headline)\" started a new thread")
    }

    /// Tidies up Folds saved before linking worked well: a Fold that's alone in its thread
    /// joins an earlier Fold's thread if they clearly share the same story (lots of key words).
    /// Quick (no Apple Intelligence), so it runs each time the app opens.
    func joinLoneFolds() {
        let cutoff = Date.now.addingTimeInterval(-Double(Self.lookBackDays) * 86_400)
        let descriptor = FetchDescriptor<SavedFold>(
            predicate: #Predicate { $0.savedAt >= cutoff && $0.threadID != nil },
            sortBy: [SortDescriptor(\.savedAt)]
        )
        let all = (try? context.fetch(descriptor)) ?? []
        var joined = 0

        for saved in all {
            guard let story = saved.story, let ownThread = saved.threadID,
                  all.filter({ $0.threadID == ownThread }).count == 1 else { continue }
            // Earlier Folds in other threads that clearly tell the same story.
            let words = keyWords(of: story)
            let match = all.first { other in
                guard other.savedAt < saved.savedAt, let otherThread = other.threadID, otherThread != ownThread,
                      let otherStory = other.story else { return false }
                return words.intersection(keyWords(of: otherStory)).count >= Self.clearlySameWords
            }
            guard let match, let threadID = match.threadID else { continue }

            saved.join(thread: threadID, changeSummary: story.facts.first)
            thread(id: threadID)?.updatedAt = max(thread(id: threadID)?.updatedAt ?? .distantPast, saved.savedAt)
            // The lone thread is empty now.
            if let empty = thread(id: ownThread) { context.delete(empty) }
            joined += 1
        }
        if joined > 0 {
            save()
            foldLog("Deep dives: joined \(joined) earlier Folds to their ongoing stories")
        }
    }

    /// Earlier Folds that could be the same story: at least 2 shared key words, from the last 30 days.
    /// Closest matches first, at most 10, and only one per thread (asking twice about the same
    /// thread would give the same answer). The topic isn't required to match, because
    /// Apple Intelligence can file the same story under different topics (e.g. Politics, then Justice).
    private func candidates(for story: FoldStory) -> [(saved: SavedFold, story: FoldStory, shared: Int)] {
        let cutoff = Date.now.addingTimeInterval(-Double(Self.lookBackDays) * 86_400)
        let newID = story.id
        let descriptor = FetchDescriptor<SavedFold>(
            predicate: #Predicate { $0.savedAt >= cutoff && $0.storyID != newID }
        )
        let recent = (try? context.fetch(descriptor)) ?? []
        let newWords = keyWords(of: story)

        let scored = recent.compactMap { saved -> (saved: SavedFold, story: FoldStory, shared: Int)? in
            guard let older = saved.story else { return nil }
            let shared = newWords.intersection(keyWords(of: older)).count
            return shared >= Self.minimumSharedWords ? (saved, older, shared) : nil
        }
        var seenThreads = Set<String>()
        return scored
            .sorted { $0.shared > $1.shared }
            .filter { candidate in
                // Folds without a thread yet are all different; Folds in a thread count once.
                guard let threadID = candidate.saved.threadID else { return true }
                return seenThreads.insert(threadID).inserted
            }
            .prefix(Self.maxCandidates)
            .map { $0 }
    }

    /// The key words of a Fold's headline and facts (the same rules used to match news coverage).
    private func keyWords(of story: FoldStory) -> Set<String> {
        StoryGrouper.keywords(in: Article(
            id: story.id,
            title: story.headline,
            summary: story.facts.joined(separator: " "),
            sourceName: "",
            publishedAt: nil,
            imageURL: nil,
            articleURL: URL(filePath: "/")
        ))
    }

    /// Asks Apple Intelligence whether two Folds are the same ongoing story.
    /// Returns `nil` if it can't answer (e.g. the safety filter blocked it), which counts as "no".
    private func sameStoryCheck(newer: FoldStory, older: FoldStory) async -> SameStoryAnswer? {
        let prompt = """
            Older Fold (\(older.publishedAt.formatted(date: .abbreviated, time: .omitted))):
            \(Self.describe(older))

            Newer Fold (\(newer.publishedAt.formatted(date: .abbreviated, time: .omitted))):
            \(Self.describe(newer))
            """
        do {
            let session = LanguageModelSession(instructions: Self.sameStoryInstructions)
            return try await session.respond(to: prompt, generating: SameStoryAnswer.self).content
        } catch {
            // Apple's default safety filter often blocks news about conflicts or crime.
            // Ask again in the mode Apple provides for news (plain text answer).
            foldLog("Deep dives: same-story check blocked (\(error.localizedDescription)), trying news mode")
            return await sameStoryCheckInNewsMode(prompt: prompt)
        }
    }

    /// The same question in Apple's news mode, which can only answer in plain text:
    /// "YES" or "NO" on the first line, then one sentence on what's new.
    private func sameStoryCheckInNewsMode(prompt: String) async -> SameStoryAnswer? {
        do {
            let newsModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: newsModel, instructions: Self.sameStoryInstructions)
            let reply = try await session.respond(to: prompt + "\n\n" + Self.sameStoryPlainShape).content
            let lines = reply.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = lines.first?.uppercased() else { return nil }
            let isSame = first.hasPrefix("YES")
            return SameStoryAnswer(isSameStory: isSame, whatChanged: isSame ? lines.dropFirst().joined(separator: " ") : "")
        } catch {
            logger.notice("Same-story check failed in news mode too: \(String(describing: error))")
            return nil
        }
    }

    /// Starts a new thread with this Fold as its first entry.
    private func startThread(for saved: SavedFold, story: FoldStory) -> String {
        let thread = StoryThread(topic: story.category)
        context.insert(thread)
        // The first entry's line is simply its first fact: there's nothing earlier to compare with.
        saved.join(thread: thread.id, changeSummary: story.facts.first)
        return thread.id
    }

    // MARK: - Deep dive title

    /// Gives a thread a short title (e.g. "Rent Cap Law") once it has 3 Folds and becomes a Deep dive.
    /// Without Apple Intelligence there's no title, and the Deep dive uses its latest headline instead.
    func nameThreadIfNeeded(_ threadID: String) async {
        guard let thread = thread(id: threadID), thread.title == nil, SystemLanguageModel.default.isAvailable else { return }
        let folds = folds(in: threadID)
        guard folds.count >= StoryThread.deepDiveSize else { return }

        let prompt = folds.map { "- \($0.headline)" }.joined(separator: "\n")
        do {
            let session = LanguageModelSession(instructions: Self.titleInstructions)
            let title = try await session.respond(to: prompt, generating: ThreadTitle.self).content.title
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !title.isEmpty else { return }
            thread.title = title
            save()
        } catch {
            logger.notice("Couldn't title the thread: \(String(describing: error))")
        }
    }

    // MARK: - Catch up in 60 seconds, and how the sides have moved

    /// The Deep dive's written parts.
    struct Briefing {
        /// "Catch up in 60 seconds": the whole story in 4–5 short neutral sentences.
        let catchUp: String
        /// How each side's framing has changed over time. `nil` when there isn't enough to say.
        let sideAShift: String?
        let sideBShift: String?
    }

    /// The Deep dive's catch-up and "how the sides have moved", written by Apple Intelligence
    /// from the thread's Folds only. Saved in the thread, and only written again when a new
    /// Fold has joined. While it's being written, `onPartial` gets the catch-up so far (streaming).
    /// Returns `nil` quietly if Apple Intelligence can't write it.
    func briefing(threadID: String, folds: [FoldStory], onPartial: (String) -> Void) async -> Briefing? {
        guard let thread = thread(id: threadID), folds.count >= 2 else { return nil }

        // Already written for this many Folds? Use the saved one.
        if let saved = thread.catchUp, thread.catchUpFoldCount == folds.count {
            return Briefing(catchUp: saved, sideAShift: thread.sideAShift, sideBShift: thread.sideBShift)
        }
        guard SystemLanguageModel.default.isAvailable else { return nil }

        // Oldest first, so the model reads the story in the order it happened.
        let ordered = folds.sorted { $0.publishedAt < $1.publishedAt }
        let prompt = ordered.map { fold in
            "\(fold.publishedAt.formatted(date: .abbreviated, time: .omitted)):\n\(Self.describeWithSides(fold))"
        }.joined(separator: "\n\n")

        var written: DeepDiveBriefing?
        do {
            // Streaming: the catch-up appears on screen sentence by sentence as it's written.
            let session = LanguageModelSession(instructions: Self.briefingInstructions)
            let stream = session.streamResponse(to: prompt, generating: DeepDiveBriefing.self)
            for try await snapshot in stream {
                if let soFar = snapshot.content.catchUp {
                    onPartial(soFar)
                }
            }
            written = try await stream.collect().content
        } catch {
            // Apple's default safety filter often blocks news about conflicts or crime.
            // Try once more in the mode Apple provides for summarising news (plain JSON, no streaming).
            logger.notice("Briefing failed, trying news mode: \(String(describing: error))")
            written = await briefingInNewsMode(prompt: prompt)
        }
        guard let written else { return nil }

        // Never show numbers that aren't in the Folds' facts.
        let catchUp = written.catchUp.trimmingCharacters(in: .whitespacesAndNewlines)
        let allFacts = ordered.flatMap(\.facts).joined(separator: " ")
        guard !catchUp.isEmpty, TextFolder.numbers(in: catchUp).isSubset(of: TextFolder.numbers(in: allFacts)) else {
            logger.notice("The catch-up didn't pass our checks.")
            return nil
        }

        // "How the sides have moved" needs at least 2 Folds with real outlets on both sides.
        let withSides = ordered.filter { !$0.leftSide.sourceNames.isEmpty && !$0.rightSide.sourceNames.isEmpty }
        let enoughForSides = withSides.count >= 2
        let briefing = Briefing(
            catchUp: catchUp,
            sideAShift: enoughForSides ? Self.nonEmpty(written.sideAShift) : nil,
            sideBShift: enoughForSides ? Self.nonEmpty(written.sideBShift) : nil
        )

        thread.catchUp = briefing.catchUp
        thread.sideAShift = briefing.sideAShift
        thread.sideBShift = briefing.sideBShift
        thread.catchUpFoldCount = folds.count
        save()
        return briefing
    }

    /// The second try, for briefings the default safety filter blocked.
    private func briefingInNewsMode(prompt: String) async -> DeepDiveBriefing? {
        do {
            let newsModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: newsModel, instructions: Self.briefingInstructions)
            let reply = try await session.respond(to: prompt + "\n\n" + Self.briefingJSONShape).content
            guard
                let start = reply.firstIndex(of: "{"),
                let end = reply.lastIndex(of: "}"),
                let data = String(reply[start...end]).data(using: .utf8)
            else { return nil }
            return try JSONDecoder().decode(DeepDiveBriefing.self, from: data)
        } catch {
            logger.notice("Briefing failed in news mode too: \(String(describing: error))")
            return nil
        }
    }

    /// The Folds in a thread.
    private func folds(in threadID: String) -> [FoldStory] {
        let id: String? = threadID
        let descriptor = FetchDescriptor<SavedFold>(predicate: #Predicate { $0.threadID == id })
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.story)
    }

    /// `nil` for empty text (the model sometimes writes "" instead of leaving a field out).
    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // MARK: - Helpers

    /// A Fold written out for the model with both sides' framing, for "how the sides have moved".
    private static func describeWithSides(_ story: FoldStory) -> String {
        var text = describe(story)
        if !story.leftSide.sourceNames.isEmpty && !story.rightSide.sourceNames.isEmpty {
            text += "\nSide A framing: \(story.leftSide.label). \(story.leftSide.summary)"
            text += "\nSide B framing: \(story.rightSide.label). \(story.rightSide.summary)"
        }
        return text
    }

    /// A Fold written out for the model: its headline and facts only.
    private static func describe(_ story: FoldStory) -> String {
        "Headline: \(story.headline)\nFacts:\n" + story.facts.map { "- \($0)" }.joined(separator: "\n")
    }

    private func savedFold(id: String) -> SavedFold? {
        var descriptor = FetchDescriptor<SavedFold>(predicate: #Predicate { $0.storyID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func thread(id: String) -> StoryThread? {
        var descriptor = FetchDescriptor<StoryThread>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func save() {
        do {
            try context.save()
        } catch {
            logger.error("Couldn't save a story thread: \(error.localizedDescription)")
        }
    }

    // MARK: - What the model is told

    /// How the news-mode answer must look.
    private static let sameStoryPlainShape = """
        Answer on the first line with only YES or NO. If YES, write one short neutral sentence on the \
        second line saying what is new in the newer briefing, using only its facts.
        """

    private static let sameStoryInstructions = """
        You are the assistant in Evenfold, a news reading app. You compare two short news briefings.

        Decide if they are about the same ongoing news story: the same event, or a later development \
        of it (for example, a vote after a debate about the same bill). Two different stories that only \
        share a topic or a country are not the same story.

        If they are the same story, describe in one short, neutral sentence what is new in the newer briefing. \
        Only use facts from the briefings.
        """

    private static let titleInstructions = """
        You name an ongoing news story. You are given the headlines of several briefings about it.
        Write a short, neutral title of 2 to 4 words in title case, e.g. "Rent Cap Law" or "Spanish Election".
        No dates, no opinions, no punctuation.
        """

    private static let briefingInstructions = """
        You are the assistant in Evenfold, a news reading app. You are given short briefings about one \
        ongoing news story, oldest first. Some include how two groups of outlets (Side A and Side B) framed it.

        Rules:
        - Only use facts from the briefings. Never add facts, names, quotes or numbers.
        - Never say or hint who is right. Be neutral.
        - Write plain English, with no headings or lists.
        """

    private static let briefingJSONShape = """
        Answer only with JSON in this shape:
        {"catchUp": "4 or 5 short sentences", "sideAShift": "one short line, or empty", "sideBShift": "one short line, or empty"}
        """
}

// MARK: - What the model fills in

/// The Deep dive's written parts. The catch-up comes first, so it streams onto the screen first.
@Generable
nonisolated struct DeepDiveBriefing: Codable {
    @Guide(description: "4 or 5 short neutral sentences that catch someone up on the whole story: what happened, what everyone agrees on, where the sides disagree, and what happens next (only if the briefings say)")
    var catchUp: String

    @Guide(description: "One short line on how Side A's framing has changed from the earliest to the latest briefing. Empty if the briefings don't show a change")
    var sideAShift: String?

    @Guide(description: "One short line on how Side B's framing has changed from the earliest to the latest briefing. Empty if the briefings don't show a change")
    var sideBShift: String?
}

/// A short title for a Deep dive.
@Generable
nonisolated struct ThreadTitle {
    @Guide(description: "A neutral 2 to 4 word title for the ongoing story, e.g. \"Rent Cap Law\"")
    var title: String
}

/// The answer to "Is this the same ongoing story?".
@Generable
nonisolated struct SameStoryAnswer {
    // Asked first, so the model decides before writing anything else.
    @Guide(description: "True only if both briefings are about the same ongoing news story")
    var isSameStory: Bool

    @Guide(description: "If true: one short neutral sentence on what is new in the newer briefing, using only its facts. If false: empty")
    var whatChanged: String
}
