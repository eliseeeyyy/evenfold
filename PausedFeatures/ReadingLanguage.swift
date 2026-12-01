import Foundation
import FoundationModels

/// The language the person wants to read news in (chosen in Settings).
/// Headlines and summaries in other languages are translated into it,
/// and Apple Intelligence writes Folds and summaries in it when it can.
nonisolated enum ReadingLanguage {

    /// Where the choice is saved (use with `@AppStorage(ReadingLanguage.storageKey)`).
    static let storageKey = "readingLanguage"

    /// Languages people can pick. All are supported by Apple's Translation framework.
    static let choices = ["en", "de", "fr", "es", "it", "pt", "nl", "pl", "uk", "ru", "tr"]

    /// The chosen language code, e.g. "en".
    /// Until the person picks one, it's the language the app itself is shown in (English),
    /// not the iPhone's language: someone reading an English app wants English news,
    /// even if their iPhone is set to, say, German.
    static var code: String {
        if let saved = UserDefaults.standard.string(forKey: storageKey) {
            return saved
        }
        let appLanguage = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "en"
        return choices.contains(appLanguage) ? appLanguage : "en"
    }

    /// The chosen language, for the Translation framework.
    static var language: Locale.Language {
        Locale.Language(identifier: code)
    }

    /// A language's name in the app's own language, e.g. "German", for the picker.
    static func displayName(for code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code
    }

    /// The language Apple Intelligence writes in: the reading language if the model
    /// supports it, otherwise English. Written in English (e.g. "German"),
    /// because it goes into the model's instructions.
    static var aiLanguageName: String {
        Locale(identifier: "en").localizedString(forLanguageCode: aiLanguageCode) ?? "English"
    }

    /// The code of the language Apple Intelligence writes in, e.g. "de".
    /// Saved Folds remember it, so they're remade after the reading language changes.
    static var aiLanguageCode: String {
        SystemLanguageModel.default.supportsLocale(Locale(identifier: code)) ? code : "en"
    }
}
