import SwiftUI

/// One story in a list: the headline, a meta line underneath, and on the right how long ago
/// it was published (see `TimeLabel`) above the story's photo (or a chevron when there's no photo).
/// Put several inside a `CardGroup` to get the rounded group with inset separators.
struct StoryRow: View {
    let headline: String
    /// e.g. "Politics · 2h ago · BBC News".
    let meta: String
    /// Shows the tiny coverage bar when the outlets' leans are known.
    var coverage: Coverage? = nil
    /// The story's photo, shown as a small square on the right.
    var imageURL: URL? = nil
    /// Hide the chevron for rows that don't open another page.
    var showsChevron = true
    /// Shows "◐ Both sides" for stories covered by a left-side and a right-side outlet.
    var hasBothSides = false
    /// When the story was published: shown as "12m", "3h"… on the right. `nil` shows nothing.
    var publishedAt: Date? = nil
    /// True when the feed gave no date, so the time is when Evenfold first saw it ("~12m").
    var isTimeEstimated = false
    /// Slightly dimmer headline (85%), for older sections like "Earlier Today".
    var isDimmed = false
    /// True once the person has read the story: a dimmer headline (85%) and a small checkmark by the time.
    var isRead = false
    /// True for a story the server is about to fold (2+ outlets, under 30 minutes old): shows "Folding soon".
    var isFoldingSoon = false

    /// The photo's size, growing a little with Dynamic Type.
    @ScaledMetric(relativeTo: .headline) private var thumbnailSize: CGFloat = 72

    var body: some View {
        HStack(spacing: EvenfoldTheme.gapMedium) {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                Text(headline)
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary.opacity(isDimmed || isRead ? 0.85 : 1))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)

                Text(verbatim: meta)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                if hasBothSides {
                    BothSidesLabel()
                }

                if isFoldingSoon {
                    Label("Folding soon", systemImage: "hourglass")
                        .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }

                if let coverage {
                    CoverageBar(coverage: coverage, isCompact: true)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .padding(.top, EvenfoldTheme.gapTiny)
                }
            }

            Spacer(minLength: 0)

            // On the right: how long ago, then the photo (or a chevron).
            VStack(alignment: .trailing, spacing: EvenfoldTheme.gapSmall) {
                HStack(spacing: EvenfoldTheme.gapTiny) {
                    if isRead {
                        Image(systemName: "checkmark")
                            .font(EvenfoldTheme.Fonts.note)
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                            .accessibilityHidden(true)
                    }
                    if let publishedAt {
                        TimeLabel(date: publishedAt, isEstimated: isTimeEstimated)
                    }
                }
                if let imageURL {
                    // The normal-size photo: plenty for a small square, and much lighter to scroll.
                    NewsImage(url: imageURL, isThumbnail: true)
                        .frame(width: thumbnailSize, height: thumbnailSize)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        // VoiceOver reads the row as one item, and says "Read" for read stories.
        .accessibilityElement(children: .combine)
        .accessibilityValue(isRead ? Text("Read") : Text(verbatim: ""))
    }
}

/// A rounded group of rows on the card colour, with thin separators between them
/// that start at the text (not the edge), like Apple's Settings.
struct CardGroup<Content: View>: View {
    /// How round the corners are (the usual card corner unless asked otherwise).
    var cornerRadius: CGFloat = EvenfoldTheme.cornerCard
    /// The rows' colour (the card colour unless asked otherwise, e.g. inside another card).
    var background: Color = EvenfoldTheme.card
    /// True for long lists (like Today's): rows are only built as they scroll into view,
    /// which keeps scrolling smooth. Short groups don't need it.
    var isLazy = false
    @ViewBuilder let content: Content

    var body: some View {
        Group {
            if isLazy {
                LazyVStack(spacing: 0) { rowsWithSeparators }
            } else {
                VStack(spacing: 0) { rowsWithSeparators }
            }
        }
        .background(background, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Each row, with a separator under all but the last.
    private var rowsWithSeparators: some View {
        Group(subviews: content) { rows in
            ForEach(rows) { row in
                row
                if row.id != rows.last?.id {
                    Rectangle()
                        .fill(EvenfoldTheme.separator)
                        .frame(height: 0.5)
                        .padding(.leading, EvenfoldTheme.cardPadding)
                }
            }
        }
    }
}

/// A section title above a group, e.g. "More Folds", with an optional button on the right.
struct SectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    /// A header with nothing on the right.
    /// (Sets the properties directly rather than passing `{ EmptyView() }`, which Xcode
    /// previews can't compile.)
    init(_ title: LocalizedStringKey) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// A small uppercase label above a group, e.g. "WHAT EVERYONE AGREES ON",
/// lined up with the text inside the group.
struct GroupLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .evenfoldSectionLabel()
            .padding(.horizontal, EvenfoldTheme.cardPadding)
            .accessibilityAddTraits(.isHeader)
    }
}

extension Date {
    /// Short "time ago" text, e.g. "now", "5m ago", "2h ago", "3d ago".
    var timeAgo: String {
        let seconds = max(0, Int(Date.now.timeIntervalSince(self)))
        switch seconds {
        case ..<60: return String(localized: "now")
        case ..<3_600: return String(localized: "\(seconds / 60)m ago")
        case ..<86_400: return String(localized: "\(seconds / 3_600)h ago")
        default: return String(localized: "\(seconds / 86_400)d ago")
        }
    }
}

#Preview("StoryRow · dark") {
    ScrollView {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "More Folds") {
                Button("See All") {}
            }
            CardGroup {
                StoryRow(headline: "European leaders meet to discuss new climate targets for 2030", meta: "Politics · 2h ago · BBC News", imageURL: URL(string: "https://picsum.photos/300"))
                StoryRow(headline: "French parliament passes revised pension bill by narrow margin", meta: "Politics · 3h ago · Le Monde", coverage: Coverage(sideA: 2, sideB: 2))
                StoryRow(headline: "Germany sets 2030 deadline for gas boilers", meta: "Energy · 5h ago · Der Spiegel")
            }
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}

#Preview("StoryRow · light") {
    ScrollView {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "More Folds") {
                Button("See All") {}
            }
            CardGroup {
                StoryRow(headline: "European leaders meet to discuss new climate targets for 2030", meta: "Politics · 2h ago · BBC News", imageURL: URL(string: "https://picsum.photos/300"))
                StoryRow(headline: "French parliament passes revised pension bill by narrow margin", meta: "Politics · 3h ago · Le Monde", coverage: Coverage(sideA: 2, sideB: 2))
                StoryRow(headline: "Germany sets 2030 deadline for gas boilers", meta: "Energy · 5h ago · Der Spiegel")
            }
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.light)
}

#Preview("StoryRow · read and unread") {
    ScrollView {
        CardGroup(cornerRadius: 22) {
            StoryRow(headline: "Central bank holds interest rates at 4%", meta: "Economy · The Guardian",
                     publishedAt: .now.addingTimeInterval(-40 * 60))
            StoryRow(headline: "Storm warning issued for the west coast", meta: "Weather · Sky News",
                     publishedAt: .now.addingTimeInterval(-25 * 60), isRead: true)
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}
