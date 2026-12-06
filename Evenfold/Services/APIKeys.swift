import Foundation

/// Reads secret keys from `Secrets.plist`.
/// That file is listed in `.gitignore`, so your key is never uploaded to Git.
/// Xcode copies it into the app when it builds, so the app can read it on the phone.
enum APIKeys {
    /// The NewsData.io API key, or `nil` if it hasn't been added yet.
    static var newsData: String? {
        value(for: "NEWSDATA_API_KEY")
    }

    /// Evenfold's server, e.g. https://evenfold-server.….workers.dev, or `nil` if it isn't set.
    static var serverURL: URL? {
        value(for: "EVENFOLD_SERVER_URL").flatMap(URL.init(string:))
    }

    /// The key the app sends to the server in the "X-Evenfold-Key" header, or `nil` if it isn't set.
    static var serverKey: String? {
        value(for: "EVENFOLD_APP_KEY")
    }

    /// The text saved under `name` in Secrets.plist. `nil` if it's missing, empty or the placeholder.
    private static func value(for name: String) -> String? {
        guard
            let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
            let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let text = plist[name] as? String
        else {
            return nil
        }

        // Treat the placeholder text (or an empty value) as "no key".
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "PASTE_YOUR_KEY_HERE" {
            return nil
        }
        return trimmed
    }
}
