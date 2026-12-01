import Foundation

/// Reads secret keys from `Secrets.plist`.
/// That file is listed in `.gitignore`, so your key is never uploaded to Git.
enum APIKeys {
    /// The NewsData.io API key, or `nil` if it hasn't been added yet.
    static var newsData: String? {
        guard
            let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
            let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let key = plist["NEWSDATA_API_KEY"] as? String
        else {
            return nil
        }

        // Treat the placeholder text (or an empty value) as "no key".
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "PASTE_YOUR_KEY_HERE" {
            return nil
        }
        return trimmed
    }
}
