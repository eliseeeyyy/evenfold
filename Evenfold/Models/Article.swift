import Foundation

/// One news story shown in the app.
/// This is *our* app's model. It doesn't depend on any news provider,
/// so it stays the same if you switch to a different news API later.
/// `Codable` lets feeds be saved to disk, so they don't have to be downloaded again.
nonisolated struct Article: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    /// A short description of the story, if the news provider gives one.
    let summary: String?
    let sourceName: String
    var publishedAt: Date?
    let imageURL: URL?
    let articleURL: URL
    /// Two-letter code of the country the outlet is in (e.g. "de"), if known.
    /// Used to show a flag when stories from several countries are mixed together.
    var countryCode: String? = nil
    /// True if the outlet filed this under world news (e.g. a German outlet writing about the US).
    /// A country's headlines leave these out, so they stay about that country.
    var isWorldNews = false
    /// The story's topic, e.g. "Politics", if the news provider says. Shown on Today's cards.
    var category: String? = nil
    /// The headline to show for this story until its Fold (with its neutral headline) is ready:
    /// the headline of the most centrist outlet covering the story (centre first, then unknown).
    /// Never a left-side or right-side outlet's headline. `nil` when no such outlet covers it.
    /// Filled in on Today by `DailyFoldPicker`.
    var neutralTitle: String? = nil
    /// True when the feed gave no date (or one that couldn't be read), so `publishedAt` is
    /// the time Evenfold first saw the story, not the time the outlet published it.
    /// Optional so stories saved before this existed (e.g. bookmarks) still load; `nil` means no.
    var isTimeEstimated: Bool? = nil

    /// The outlet's country, if known.
    var country: Country? {
        countryCode.map(Country.with(code:))
    }
}
