import Foundation
import os

/// A small file cache: saves results by a text key and forgets them after `maxAge`.
/// Used so the same European coverage or Following feed isn't downloaded twice,
/// which keeps the app well inside NewsData's free request limit.
final class ResultCache<Value: Codable> {

    /// One saved result and when it was saved.
    private struct Entry: Codable {
        let value: Value
        let savedAt: Date
    }

    private var entries: [String: Entry] = [:]
    private let fileURL: URL
    private let maxAge: TimeInterval
    private let logger = Logger(subsystem: "Evenfold", category: "ResultCache")

    /// - Parameters:
    ///   - name: The file name in Caches, e.g. "europe".
    ///   - maxAge: How long a result stays fresh, in seconds.
    init(name: String, maxAge: TimeInterval) {
        self.fileURL = URL.cachesDirectory.appending(path: "\(name).json")
        self.maxAge = maxAge
        load()
    }

    /// The saved result for this key, if there is one and it's still fresh.
    func value(for key: String) -> Value? {
        guard let entry = entries[key], Date.now.timeIntervalSince(entry.savedAt) < maxAge else {
            return nil
        }
        return entry.value
    }

    /// The saved result even if it's older than `maxAge` (up to a day old), and whether it's still fresh.
    /// Lets a screen show old news straight away while new news downloads.
    func savedValue(for key: String) -> (value: Value, isFresh: Bool)? {
        guard let entry = entries[key] else { return nil }
        return (entry.value, Date.now.timeIntervalSince(entry.savedAt) < maxAge)
    }

    /// Saves a result and writes the cache file.
    func save(_ value: Value, for key: String) {
        entries[key] = Entry(value: value, savedAt: .now)
        write()
    }

    // MARK: - Reading and writing the file

    private func load() {
        guard
            let data = try? Data(contentsOf: fileURL),
            let saved = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return }
        // Drop anything that's too old. Old results are kept for up to a day (see `savedValue`).
        let keepFor = max(maxAge, 24 * 60 * 60)
        entries = saved.filter { Date.now.timeIntervalSince($0.value.savedAt) < keepFor }
    }

    private func write() {
        do {
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            // Not serious: the result will just be downloaded again next time.
            logger.error("Couldn't save cache \(self.fileURL.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
