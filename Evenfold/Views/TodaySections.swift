import SwiftUI

/// The time sections on Today, newest first.
///
/// A story goes in a section by how long ago it was published (its `publishedAt`):
/// - Just Now: under 30 minutes
/// - Last Hour: 30 to 60 minutes
/// - Earlier Today: 1 to 24 hours
/// - Yesterday: 24 to 48 hours
/// Anything older isn't shown (the feeds only keep the last 48 hours anyway).
enum TimeSection: CaseIterable, Identifiable {
    case justNow, lastHour, earlierToday, yesterday

    var id: Self { self }

    /// The section a story published at `date` belongs in, `now`, or `nil` if it's older than 48 hours.
    /// A story with no date counts as just published.
    static func section(for date: Date?, now: Date) -> TimeSection? {
        let minutes = now.timeIntervalSince(date ?? now) / 60
        switch minutes {
        case ..<30: return .justNow
        case ..<60: return .lastHour
        case ..<(24 * 60): return .earlierToday
        case ..<(48 * 60): return .yesterday
        default: return nil
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .justNow: "Just Now"
        case .lastHour: "Last Hour"
        case .earlierToday: "Earlier Today"
        case .yesterday: "Yesterday"
        }
    }

    /// The small text on the right of the header.
    var range: LocalizedStringKey {
        switch self {
        case .justNow: "Under 30 min"
        case .lastHour: "30–60 min"
        case .earlierToday: "1–24 hours"
        case .yesterday: "24–48 hours"
        }
    }

    /// Older sections are a little dimmer, so the fresh news stands out.
    var isDimmed: Bool {
        self == .earlierToday || self == .yesterday
    }
}

/// The time filter at the top of Today. Saved between launches (`@AppStorage`).
enum TodayTimeFilter: String, CaseIterable, Identifiable {
    case all, thirtyMinutes, oneHour, today

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .thirtyMinutes: "30 min"
        case .oneHour: "1 hour"
        case .today: "Today"
        }
    }

    /// The sections this filter shows.
    var sections: [TimeSection] {
        switch self {
        case .all: TimeSection.allCases
        case .thirtyMinutes: [.justNow]
        case .oneHour: [.justNow, .lastHour]
        case .today: [.justNow, .lastHour, .earlierToday]
        }
    }

    /// The calm message when the filter shows nothing.
    var emptyMessage: LocalizedStringKey {
        switch self {
        case .all: "No stories right now"
        case .thirtyMinutes: "Nothing new in the last 30 minutes"
        case .oneHour: "Nothing new in the last hour"
        case .today: "Nothing new today"
        }
    }
}

/// The stories under the Daily Fold card, in time sections (see `TimeSection`).
/// Each section's stories sit in one rounded group; empty sections are hidden.
/// It works out the sections again every minute (`TimelineView`), so a story moves from
/// "Just Now" to "Last Hour" on its own while the screen is open.
struct TimeSectionsView<Row: View>: View {
    /// The stories to show (already filtered by topic and "Both sides"), any order.
    let articles: [Article]
    let filter: TodayTimeFilter
    /// The calm message when there's nothing to show (usually the filter's own).
    var emptyMessage: LocalizedStringKey? = nil
    /// Shown when the filter leaves nothing, e.g. to switch back to "All".
    var onShowAll: () -> Void = {}
    /// One story's row. `isDimmed` is true in the older sections.
    @ViewBuilder let row: (_ article: Article, _ isDimmed: Bool) -> Row

    var body: some View {
        TimelineView(.everyMinute) { context in
            let groups = Self.grouped(articles, now: context.date, showing: filter.sections)

            if groups.isEmpty {
                emptyState
            } else {
                // Lazy: sections and their rows are only built as they scroll into view.
                LazyVStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                    ForEach(groups, id: \.section) { group in
                        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                            TimeSectionHeader(section: group.section)
                            CardGroup(cornerRadius: 22, isLazy: true) {
                                ForEach(group.articles) { article in
                                    row(article, group.section.isDimmed)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Stories sorted into the filter's sections, newest first inside each. Empty sections are left out.
    static func grouped(_ articles: [Article], now: Date, showing sections: [TimeSection]) -> [(section: TimeSection, articles: [Article])] {
        let bySection = Dictionary(grouping: articles) { TimeSection.section(for: $0.publishedAt, now: now) }
        return sections.compactMap { section in
            let stories = (bySection[section] ?? [])
                .sorted { ($0.publishedAt ?? now) > ($1.publishedAt ?? now) }
            return stories.isEmpty ? nil : (section, stories)
        }
    }

    /// "Nothing new in the last 30 minutes" and a button to show everything.
    private var emptyState: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            Text(emptyMessage ?? filter.emptyMessage)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Show all news", action: onShowAll)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, EvenfoldTheme.gapHuge)
    }
}

/// A section's header: its title on the left, its time range on the right.
/// "Just Now" has a small glowing white dot; the older sections are dimmer.
struct TimeSectionHeader: View {
    let section: TimeSection

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
            if section == .justNow {
                Circle()
                    .fill(EvenfoldTheme.textPrimary)
                    .frame(width: 7, height: 7)
                    // A soft glow around the dot.
                    .shadow(color: EvenfoldTheme.textPrimary.opacity(0.7), radius: 4)
                    .alignmentGuide(.firstTextBaseline) { dimensions in dimensions[.bottom] - 1 }
                    .accessibilityHidden(true)
            }
            Text(section.title)
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(section.isDimmed ? EvenfoldTheme.textSecondary : EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(section.range)
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }
    }
}

#Preview("Time sections") {
    /// Stories published 5 and 25 minutes ago (Just Now), 45 minutes (Last Hour),
    /// 3 hours (Earlier Today) and yesterday.
    let samples: [(minutesAgo: Double, title: String, outlet: String)] = [
        (5, "Parliament votes on the new rent cap bill", "BBC News"),
        (25, "Storm warning issued for the west coast", "Sky News"),
        (45, "Central bank holds interest rates at 4%", "The Guardian"),
        (180, "Teachers' unions respond to curriculum plans", "The Telegraph"),
        (26 * 60, "Rail strike called off after late-night talks", "The Independent"),
    ]
    let articles = samples.enumerated().map { index, sample in
        Article(
            id: "sample-\(index)",
            title: sample.title,
            summary: nil,
            sourceName: sample.outlet,
            publishedAt: .now.addingTimeInterval(-sample.minutesAgo * 60),
            imageURL: nil,
            articleURL: URL(filePath: "/")
        )
    }
    ScrollView {
        TimeSectionsView(articles: articles, filter: .all) { article, isDimmed in
            StoryRow(
                headline: article.title,
                meta: article.metaLine(includesTime: false),
                hasBothSides: article.id == "sample-0",
                publishedAt: article.publishedAt,
                isDimmed: isDimmed
            )
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}
