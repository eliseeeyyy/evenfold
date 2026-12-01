import SwiftUI
import Translation
import os

/// Log messages about translation, shown in Xcode's console (filter: "Translation").
private let translationLog = Logger(subsystem: "Evenfold", category: "Translation")

/// Keeps translated headlines and summaries, shared by every screen.
/// Translation happens on-device with Apple's Translation framework, so it's free and private.
///
/// How it works:
/// - If a language (e.g. German → English) is already downloaded on the iPhone,
///   headlines are translated straight away, with no pop-ups.
/// - If not, a banner asks the person to download it (see `translatesArticles(_:)`).
@Observable
final class ArticleTranslations {

    /// The one shared copy, so a headline translated on Today is already translated on News.
    static let shared = ArticleTranslations()

    /// Languages (e.g. ["de"]) that couldn't be translated automatically: they need
    /// downloading, or something went wrong. Screens show a banner with a button for these.
    private(set) var languagesNeedingDownload: [String] = []
    /// What went wrong for a language, e.g. ["de": "…"], shown in the banner. Empty if it
    /// simply needs downloading.
    private(set) var problems: [String: String] = [:]

    /// Translations by key "language|articleID", e.g. "en|abc123".
    /// Including the language means changing the reading language translates again.
    private var titles: [String: String] = [:]
    private var summaries: [String: String] = [:]

    /// Each article's detected language, e.g. "de", worked out once and remembered.
    /// `@ObservationIgnored`: it's only a speed-up, so filling it in shouldn't redraw screens.
    @ObservationIgnored private var detectedLanguages: [String: String] = [:]
    /// Languages being translated right now, so two screens don't translate the same ones twice.
    @ObservationIgnored private var busyLanguages: Set<String> = []

    private init() {}

    // MARK: - Reading translations

    /// The translated headline in the reading language, or `nil` if there isn't one (yet).
    func title(for article: Article) -> String? {
        titles[key(for: article)]
    }

    /// The translated description in the reading language, or `nil` if there isn't one (yet).
    func summary(for article: Article) -> String? {
        summaries[key(for: article)]
    }

    /// True if the article is in another language and has no translation yet
    /// (it's on the way, or waiting for the person to tap the banner).
    func isTranslating(_ article: Article) -> Bool {
        needsTranslation(article) && title(for: article) == nil
    }

    /// True if the article's language is waiting for the person to tap the banner.
    func isWaitingForDownload(_ article: Article) -> Bool {
        guard let code = language(of: article) else { return false }
        return isTranslating(article) && languagesNeedingDownload.contains(code)
    }

    // MARK: - Translating

    /// The languages (e.g. ["de", "fr"]) that still have articles waiting to be translated.
    func languagesWaiting(in articles: [Article]) -> [String] {
        var languages: [String] = []
        for article in articles where isTranslating(article) {
            if let code = language(of: article), !languages.contains(code) {
                languages.append(code)
            }
        }
        return languages
    }

    /// Translates every waiting article whose language is already downloaded.
    /// Languages that aren't downloaded yet are added to `languagesNeedingDownload`.
    func translateDownloadedLanguages(in articles: [Article]) async {
        let target = ReadingLanguage.language

        // Skip languages already waiting for the banner, and ones being translated right now.
        for code in languagesWaiting(in: articles)
        where !busyLanguages.contains(code) && !languagesNeedingDownload.contains(code) {
            let source = Locale.Language(identifier: code)
            let status = await LanguageAvailability().status(from: source, to: target)
            translationLog.notice("\(code) → \(ReadingLanguage.code): status \(String(describing: status)).")

            switch status {
            case .installed:
                // Downloaded: translate now, no pop-up needed.
                busyLanguages.insert(code)
                let session = TranslationSession(installedSource: source, target: target)
                let error = await translate(articles, using: session)
                busyLanguages.remove(code)
                // If it still failed, let the person try through Apple's translation sheet.
                if let error {
                    needsHelp(code, problem: "Translation didn't work (\(error.localizedDescription)).")
                }
            case .supported:
                // Can be translated once downloaded: ask the person (banner on screen).
                needsHelp(code, problem: nil)
            case .unsupported:
                // iOS says it can't. Still offer the banner, so the person can try through
                // Apple's own sheet, which explains the reason if it really isn't possible.
                needsHelp(code, problem: "iOS says it can't translate this language right now.")
            @unknown default:
                needsHelp(code, problem: nil)
            }
        }
    }

    /// Shows the banner for a language, with an optional explanation.
    private func needsHelp(_ code: String, problem: String?) {
        if !languagesNeedingDownload.contains(code) {
            languagesNeedingDownload.append(code)
        }
        problems[code] = problem
    }

    /// Called after the banner's attempt: hides the banner if it worked,
    /// or shows what went wrong so the person can try again.
    func bannerAttemptFinished(for code: String, error: Error?) {
        if let error {
            problems[code] = "Translation didn't work (\(error.localizedDescription)). You can try again."
        } else {
            languagesNeedingDownload.removeAll { $0 == code }
            problems[code] = nil
        }
    }

    /// Translates the waiting headlines and descriptions that are in the session's language.
    /// - Returns: The error if it failed, or `nil` if it worked.
    @discardableResult
    func translate(_ articles: [Article], using session: TranslationSession) async -> Error? {
        let sourceCode = session.sourceLanguage?.languageCode?.identifier
        let waiting = articles.filter { isTranslating($0) && language(of: $0) == sourceCode }
        guard !waiting.isEmpty else { return nil }

        // Headline requests start with "t|", description requests with "s|",
        // so we know where each translation belongs.
        var requests: [TranslationSession.Request] = []
        for article in waiting {
            requests.append(.init(sourceText: article.title, clientIdentifier: "t|" + key(for: article)))
            if let summary = article.summary {
                requests.append(.init(sourceText: summary, clientIdentifier: "s|" + key(for: article)))
            }
        }

        do {
            for response in try await session.translations(from: requests) {
                guard let id = response.clientIdentifier else { continue }
                let articleKey = String(id.dropFirst(2))
                if id.hasPrefix("t|") {
                    titles[articleKey] = response.targetText
                } else {
                    summaries[articleKey] = response.targetText
                }
            }
            translationLog.notice("Translated \(waiting.count) articles from \(sourceCode ?? "?").")
            return nil
        } catch {
            // The articles keep their original text; the caller shows the banner.
            translationLog.error("Translation from \(sourceCode ?? "?") failed: \(String(describing: error))")
            return error
        }
    }

    // MARK: - Helpers

    private func key(for article: Article) -> String {
        ReadingLanguage.code + "|" + article.id
    }

    /// The article's language, e.g. "de", detected from its headline (and remembered).
    private func language(of article: Article) -> String? {
        if let known = detectedLanguages[article.id] {
            return known
        }
        let detected = LanguageDetector.language(of: article.title)?.languageCode?.identifier
        detectedLanguages[article.id] = detected
        return detected
    }

    private func needsTranslation(_ article: Article) -> Bool {
        guard let code = language(of: article) else { return false }
        return code != ReadingLanguage.code
    }
}

// MARK: - Automatic translation for a screen

extension View {
    /// Translates these articles' headlines and descriptions into the reading language.
    /// If a language needs downloading first, a banner with a Download button appears.
    func translatesArticles(_ articles: [Article]) -> some View {
        modifier(TranslateArticlesModifier(articles: articles))
    }
}

/// Does the work for `translatesArticles(_:)`.
private struct TranslateArticlesModifier: ViewModifier {
    let articles: [Article]

    /// Translates again when the reading language is changed in Settings.
    @AppStorage(ReadingLanguage.storageKey) private var readingLanguage = ReadingLanguage.code

    /// Setting this starts a language download (see `.translationTask` below).
    @State private var downloadConfiguration: TranslationSession.Configuration?

    private var translations: ArticleTranslations { .shared }

    /// Changes when new articles arrive or the reading language changes, which re-runs translation.
    private var translationKey: String {
        readingLanguage + "|" + articles.map(\.id).joined(separator: ",")
    }

    func body(content: Content) -> some View {
        content
            // Translate everything in languages that are already downloaded.
            .task(id: translationKey) {
                await translations.translateDownloadedLanguages(in: articles)
            }
            // A banner when a language needs downloading first.
            .safeAreaInset(edge: .bottom) {
                if let code = translations.languagesNeedingDownload.first,
                   translations.languagesWaiting(in: articles).contains(code) {
                    downloadBanner(for: code)
                }
            }
            // Runs when the person taps Download: iOS shows its download sheet,
            // then we translate everything in that language.
            .translationTask(downloadConfiguration) { session in
                guard let code = session.sourceLanguage?.languageCode?.identifier else { return }
                do {
                    // Shows iOS's download sheet if the language isn't downloaded yet.
                    try await session.prepareTranslation()
                    let error = await translations.translate(articles, using: session)
                    translations.bannerAttemptFinished(for: code, error: error)
                } catch {
                    translationLog.error("Download of \(code) didn't finish: \(String(describing: error))")
                    translations.bannerAttemptFinished(for: code, error: error)
                }
                downloadConfiguration = nil
            }
    }

    /// "Download German to translate news" with a Download button.
    private func downloadBanner(for code: String) -> some View {
        HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: "translate")
                .font(.title3)
                .foregroundStyle(Theme.Colors.accent)

            VStack(alignment: .leading, spacing: Theme.Spacing.tiny) {
                Text("Translate \(ReadingLanguage.displayName(for: code)) news into \(ReadingLanguage.displayName(for: readingLanguage)).")
                    .font(Theme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(Theme.Colors.primaryText)
                // What went wrong last time, or what tapping will do.
                Text(translations.problems[code] ?? "iOS will ask to download the language the first time.")
                    .font(Theme.Fonts.meta)
                    .foregroundStyle(Theme.Colors.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            Button("Translate") {
                downloadConfiguration = TranslationSession.Configuration(
                    source: Locale.Language(identifier: code),
                    target: Locale.Language(identifier: readingLanguage)
                )
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.Colors.prominentButton)
        }
        .padding(Theme.Spacing.medium)
        .glassEffect(.regular, in: .rect(cornerRadius: Theme.Layout.cardCornerRadius))
        .padding(.horizontal, Theme.Spacing.large)
        .padding(.bottom, Theme.Spacing.small)
    }
}
