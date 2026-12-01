import Foundation
import FoundationModels
import os

/// Writes a longer summary of one article, on-device with Apple Intelligence.
///
/// The news API only sends a 1–2 sentence description, so:
/// 1. We download the article's web page (this doesn't use any NewsData requests).
/// 2. We pull out the paragraphs of text.
/// 3. The on-device model summarises them in 2–3 short paragraphs.
struct ArticleSummarizer {

    /// Why a longer summary couldn't be made, with messages that can be shown on screen.
    enum SummaryError: LocalizedError {
        case unavailable
        case couldNotRead
        /// Includes the reason, so it can be seen on screen.
        case couldNotSummarise(reason: String)

        var errorDescription: String? {
            switch self {
            case .unavailable:
                String(localized: "Longer summaries need Apple Intelligence, which isn't available right now.")
            case .couldNotRead:
                String(localized: "Couldn't read the full article. It may be behind a paywall. Tap below to read it on the website.")
            case .couldNotSummarise(let reason):
                String(localized: "Apple Intelligence couldn't summarise this article (\(reason)). Tap below to read it on the website.")
            }
        }
    }

    /// The most article text we send to the model, to stay within its context limit.
    private let maxTextLength = 4_000
    /// Less text than this usually means a paywall or cookie page, not the article.
    private let minTextLength = 400

    private let logger = Logger(subsystem: "Evenfold", category: "ArticleSummarizer")

    /// True if Apple Intelligence can be used on this device right now.
    var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    /// Downloads the article and returns a longer summary of it.
    func longSummary(for article: Article) async throws -> String {
        guard isAvailable else { throw SummaryError.unavailable }

        // 1. Download the page.
        var request = URLRequest(url: article.articleURL)
        // Some news sites block apps that don't look like a normal browser.
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, _) = try await URLSession.shared.data(for: request)
        let html = String(decoding: data, as: UTF8.self)

        // 2. Pull out the article text.
        let text = await Self.articleText(from: html)
        guard text.count >= minTextLength, Self.mentionsStory(text, headline: article.title) else {
            logger.notice("Couldn't read \(article.articleURL): only \(text.count) characters of text.")
            throw SummaryError.couldNotRead
        }

        // 3. Ask the model to summarise it. If that fails (e.g. the text was too long for the
        //    model), try once more with half as much text.
        do {
            return try await summarise(String(text.prefix(maxTextLength)), headline: article.title)
        } catch SummaryError.couldNotSummarise {
            logger.notice("Trying again with shorter text.")
            return try await summarise(String(text.prefix(maxTextLength / 2)), headline: article.title)
        }
    }

    // MARK: - Asking the model

    private func summarise(_ text: String, headline: String) async throws -> String {
        // Apple's mode for summarising news, which can involve sensitive topics.
        // It works because we ask for plain text, not a `@Generable` struct.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: Self.instructions)

        let prompt = """
            Headline: \(headline)

            Article text:
            \(text)
            """

        do {
            let reply = try await session.respond(to: prompt).content
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // The model says this if the text was a cookie notice, paywall, etc.
            if reply.contains("NOT_AN_ARTICLE") {
                throw SummaryError.couldNotRead
            }
            // Even in this mode, the model sometimes politely refuses.
            if reply.isEmpty || reply.hasPrefix("I'm sorry") || reply.hasPrefix("Sorry") || reply.contains("I can't help") {
                throw SummaryError.couldNotSummarise(reason: String(localized: "it declined this story"))
            }
            return reply
        } catch let error as SummaryError {
            throw error
        } catch {
            logger.notice("Summary failed: \(String(describing: error))")
            throw SummaryError.couldNotSummarise(reason: error.localizedDescription)
        }
    }

    /// The rules the model follows. The first sentence gives it its role, which
    /// Apple recommends so the model knows sensitive news topics are expected.
    // A computed property (not a fixed value), so it always uses the reading language
    // chosen in Settings right now.
    private static var instructions: String { """
        You are the news assistant in Evenfold, a news app. You summarise real news articles, \
        which can involve sensitive topics such as crime, war, abuse or political scandals, \
        in a calm and factual way.

        Rules:
        - Write 2 or 3 short paragraphs, about 150 to 200 words in total.
        - Cover what happened, who is involved, and why it matters.
        - Use only the information in the article text. Never invent facts, names, quotes or numbers.
        - Stay neutral. Don't add opinions.
        - Write plain paragraphs only: no headings, bullet points or titles.
        - Always write in English.
        - If the text is not a news article (for example a cookie notice, a login page \
        or a paywall message), reply with exactly: NOT_AN_ARTICLE
        """
    }

    // MARK: - Reading the web page

    /// Pulls the readable paragraphs out of a web page.
    /// News sites put the story in `<p>` tags, so we keep those and drop everything else.
    /// `@concurrent` runs this in the background, because big pages take a moment to scan.
    @concurrent
    nonisolated private static func articleText(from html: String) async -> String {
        // Only look at the first part of very large pages.
        let page = String(html.prefix(1_500_000))

        let paragraphs = page
            // `<p>` or `<p class="…">`, but not other tags starting with p, like `<picture>`.
            .matches(of: /<p(?:\s[^>]*)?>(.*?)<\/p>/.dotMatchesNewlines())
            .map { match in cleaned(String(match.output.1)) }
            // Very short paragraphs are usually captions, buttons or bylines.
            .filter { $0.count >= 40 }

        return paragraphs.joined(separator: "\n\n")
    }

    /// Removes HTML tags and turns codes like `&amp;` or `&#8217;` back into normal characters.
    nonisolated private static func cleaned(_ text: String) -> String {
        text
            .replacing(/<[^>]+>/, with: "")
            // Number codes, e.g. `&#8217;` (decimal) or `&#x27;` (hexadecimal).
            .replacing(/&#(\d+);/) { match in
                UInt32(match.output.1).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
            }
            .replacing(/&#x([0-9a-fA-F]+);/) { match in
                UInt32(match.output.1, radix: 16).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
            }
            .replacing("&amp;", with: "&")
            .replacing("&quot;", with: "\"")
            .replacing("&#39;", with: "'")
            .replacing("&rsquo;", with: "’")
            .replacing("&lsquo;", with: "‘")
            .replacing("&ldquo;", with: "“")
            .replacing("&rdquo;", with: "”")
            .replacing("&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Checks the text is really about this story (and not, say, a cookie page),
    /// by looking for one of the headline's distinctive words.
    private static func mentionsStory(_ text: String, headline: String) -> Bool {
        let words = StoryGrouper.searchWords(in: headline)
        guard !words.isEmpty else { return true }
        return words.contains { text.localizedCaseInsensitiveContains($0) }
    }
}
