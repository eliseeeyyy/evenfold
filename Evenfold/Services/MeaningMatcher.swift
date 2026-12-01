import Foundation
import NaturalLanguage

/// Compares what two news stories are *about*, not just which words they share,
/// using Apple's on-device English embeddings (no internet needed).
///
/// Each story's headline and description are turned into a list of numbers (a "vector").
/// Stories that mean similar things get similar numbers, even when they're worded
/// differently, e.g. "EasyJet flights resume at Edinburgh" and "Edinburgh Airport reopens".
///
/// Two ways, depending on what the device has:
/// - **Sentence embedding** (`NLEmbedding.sentenceEmbedding`): one vector for the whole text.
///   Best, but its data isn't installed on every device (it isn't on the iPhone and Mac
///   this was tested on, and apps can't download it).
/// - **Word embedding** (always there): the average of the meaning of each word. All news
///   stories look alike that way (scores are around 0.8 for almost any two), so what every
///   story has in common (the average of all stories seen) is taken away first. That spreads
///   the scores out: about 0 for unrelated stories, 0.4–0.6 for the same story.
///   Because the scale is different, it has its own thresholds (see `Mode`).
///
/// It's an actor, so it runs away from the main thread and only does one thing at a time
/// (one `NLEmbedding` can't safely be used from several threads at once).
actor MeaningMatcher {

    static let shared = MeaningMatcher()

    /// Which embedding is used, and the similarity thresholds that fit its scale.
    enum Mode: Sendable {
        case sentence
        case words

        /// With 3 or more shared key words, two stories match at this similarity or above.
        var withKeyWords: Double {
            switch self {
            case .sentence: 0.6
            case .words: 0.35
            }
        }

        /// Two stories match on meaning alone at this similarity or above.
        var alone: Double {
            switch self {
            case .sentence: 0.8
            case .words: 0.6
            }
        }
    }

    private lazy var sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
    private lazy var wordEmbedding = NLEmbedding.wordEmbedding(for: .english)

    /// The embedding in use, or `nil` if neither is on this device (then only key words count).
    var mode: Mode? {
        if sentenceEmbedding != nil { return .sentence }
        if wordEmbedding != nil { return .words }
        return nil
    }

    /// Each story's numbers, by article ID, so they're only worked out once.
    private var vectors: [String: [Double]] = [:]
    /// Running total of every word-embedding vector, to work out what all stories have in common.
    private var vectorTotal: [Double] = []
    private var vectorCount = 0

    /// How similar in meaning each candidate is to the article (by candidate ID), and the mode
    /// used. Scores are empty if this device has no English embedding.
    func similarities(of article: Article, to candidates: [Article]) -> (scores: [String: Double], mode: Mode?) {
        guard let mode else { return ([:], nil) }
        // Work out every vector first, so the "what all stories have in common" average includes them.
        let target = vector(for: article)
        let others = candidates.map { ($0.id, vector(for: $0)) }
        guard let target else { return ([:], mode) }

        // With word meanings, take away what all stories have in common (zero for sentence meanings).
        let common = mode == .words && vectorCount > 0
            ? vectorTotal.map { $0 / Double(vectorCount) }
            : Array(repeating: 0, count: target.count)
        let centredTarget = Self.subtract(common, from: target)
        var scores: [String: Double] = [:]
        for (id, other) in others {
            guard let other else { continue }
            scores[id] = Self.cosineSimilarity(centredTarget, other, minus: common)
        }
        return (scores, mode)
    }

    /// The story's numbers: headline plus the start of its description.
    private func vector(for article: Article) -> [Double]? {
        if let saved = vectors[article.id] { return saved }
        let text = article.title + ". " + String((article.summary ?? "").prefix(300))

        let vector: [Double]?
        if let sentenceEmbedding {
            vector = sentenceEmbedding.vector(for: text)
        } else {
            vector = averageWordVector(of: text)
            if let vector {
                // Add it to the running total of all stories.
                if vectorTotal.isEmpty { vectorTotal = Array(repeating: 0, count: vector.count) }
                for index in vector.indices { vectorTotal[index] += vector[index] }
                vectorCount += 1
            }
        }
        guard let vector else { return nil }
        // Keep memory small: start again after a couple of thousand stories.
        if vectors.count > 2_000 { vectors.removeAll() }
        vectors[article.id] = vector
        return vector
    }

    /// The average meaning of the text's words: words of 4 letters or more, leaving out
    /// common news words (`StoryGrouper.commonWords`), which say nothing about the story.
    private func averageWordVector(of text: String) -> [Double]? {
        guard let wordEmbedding else { return nil }
        var total = [Double](repeating: 0, count: wordEmbedding.dimension)
        var count = 0.0
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        where word.count >= 4 && !StoryGrouper.commonWords.contains(word) {
            guard let wordVector = wordEmbedding.vector(for: word) else { continue }
            for index in wordVector.indices { total[index] += wordVector[index] }
            count += 1
        }
        return count > 0 ? total.map { $0 / count } : nil
    }

    private static func subtract(_ common: [Double], from vector: [Double]) -> [Double] {
        zip(vector, common).map { $0 - $1 }
    }

    /// 1 when two vectors point the same way, 0 when they have nothing in common.
    /// `b` has `common` taken away as it goes (quicker than making a new list for every story).
    private static func cosineSimilarity(_ a: [Double], _ b: [Double], minus common: [Double]) -> Double {
        var dot = 0.0, lengthA = 0.0, lengthB = 0.0
        for index in 0..<min(a.count, b.count, common.count) {
            let x = a[index]
            let y = b[index] - common[index]
            dot += x * y
            lengthA += x * x
            lengthB += y * y
        }
        guard lengthA > 0, lengthB > 0 else { return 0 }
        return dot / (lengthA.squareRoot() * lengthB.squareRoot())
    }
}
