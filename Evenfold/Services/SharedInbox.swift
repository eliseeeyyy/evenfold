import Foundation

/// Text shared to Evenfold from another app (Safari, X, Instagram…) through the Share Extension.
///
/// The extension and the app are separate programs, so they can't call each other.
/// Instead they share a small storage space (an "App Group"): the extension puts the text
/// there, and the app picks it up — and deletes it — the next time it opens.
///
/// Keep `appGroupID` and `textKey` the same as in the extension's `ShareViewController`.
enum SharedInbox {
    static let appGroupID = "group.EvenFold.shared"
    static let textKey = "pendingSharedText"

    /// Takes the waiting shared text, if there is any, and removes it,
    /// so it's only kept for as long as it takes to open the app.
    static func takeText() -> String? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let text = defaults.string(forKey: textKey) else { return nil }
        defaults.removeObject(forKey: textKey)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
