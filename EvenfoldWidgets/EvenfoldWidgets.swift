import WidgetKit
import SwiftUI

// MARK: - The timeline: what to show, and when

/// One moment of the widget: the snapshot the app last saved (or `nil` if there isn't one yet).
struct SnapshotEntry: TimelineEntry {
    /// When this entry is shown. WidgetKit uses it to put entries in order.
    let date: Date
    let snapshot: WidgetSnapshot?
}

/// Gives WidgetKit the widget's "timeline": a list of entries, each shown from its `date`.
///
/// Evenfold's timeline has one entry (the snapshot the app saved in the App Group) and asks to
/// be refreshed in about 30 minutes. The app also asks for a refresh straight away whenever
/// Today changes (`WidgetCenter.shared.reloadAllTimelines()`). The widget never downloads news.
struct SnapshotProvider: TimelineProvider {
    /// Shown while the widget is first drawn, e.g. in the widget gallery: sample text.
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .sample)
    }

    /// A quick look, e.g. when picking the widget: the real snapshot, or a sample if there's none.
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: WidgetSnapshot.load() ?? (context.isPreview ? .sample : nil)))
    }

    /// The timeline: the saved snapshot now, then ask again in about 30 minutes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: .now, snapshot: WidgetSnapshot.load())
        let nextRefresh = Date.now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - The widget

/// Evenfold on the Lock Screen, in three sizes:
/// - Rectangular: "Daily Fold", its neutral headline and how many outlets cover it.
///   Tapping opens that Daily Fold.
/// - Circular: the Evenfold mark and how many stories are new in the last 30 minutes. Opens Today.
/// - Inline (the line above the clock): "Evenfold · 3 new stories". Opens Today.
struct EvenfoldWidgets: Widget {
    let kind = "EvenfoldLockScreen"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            EvenfoldWidgetView(entry: entry)
                // Lock Screen widgets have no background of their own.
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Evenfold")
        .description("Today's Daily Fold and how many stories are new.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

/// Picks the right layout for the size the person added.
struct EvenfoldWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            CircularView(entry: entry)
                .widgetURL(WidgetSnapshot.todayURL)
        case .accessoryInline:
            InlineView(entry: entry)
                .widgetURL(WidgetSnapshot.todayURL)
        default:
            RectangularView(entry: entry)
                .widgetURL(entry.snapshot?.foldURL ?? WidgetSnapshot.todayURL)
        }
    }
}

// MARK: - The three sizes

/// "◐ DAILY FOLD", the neutral headline (two lines at most), then "Both sides · 7 outlets".
/// If the snapshot is more than 6 hours old, the last line says "Updated 7h ago" instead.
struct RectangularView: View {
    let entry: SnapshotEntry

    var body: some View {
        // The rectangular widget has room for about three lines of text, so the label and the
        // footnote are small and the headline gets first claim on the space (`layoutPriority`).
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                WidgetMark(size: 9)
                    // On the Lock Screen, "accentable" parts can be tinted differently from the rest.
                    .widgetAccentable()
                Text("DAILY FOLD")
                    .font(.caption2.bold())
                    .widgetAccentable()
            }

            if let snapshot = entry.snapshot {
                Text(snapshot.neutralHeadline)
                    .font(.headline)
                    .lineLimit(2)
                    // Always room for both lines; the small footnote gives way first.
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)

                Text(footnote(for: snapshot))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("Open Evenfold to load today's news")
                    .font(.headline)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "Both sides · 7 outlets", "7 outlets", or (more than 6 hours old) "Updated 7h ago".
    private func footnote(for snapshot: WidgetSnapshot) -> String {
        if let age = snapshot.ageLabel(at: entry.date) {
            return age
        }
        let outlets = String(AttributedString(localized: "^[\(snapshot.outletCount) outlet](inflect: true)").characters)
        return snapshot.hasBothSides ? String(localized: "Both sides · \(outlets)") : outlets
    }
}

/// The Evenfold mark in a round background, with the number of new stories underneath
/// (hidden when there are none).
struct CircularView: View {
    let entry: SnapshotEntry

    var body: some View {
        let newCount = entry.snapshot?.freshNewCount(at: entry.date) ?? 0
        ZStack {
            // The standard soft round background for circular Lock Screen widgets.
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                WidgetMark(size: newCount > 0 ? 18 : 24)
                    .widgetAccentable()
                if newCount > 0 {
                    Text("\(newCount)")
                        .font(.caption.bold())
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(newCount > 0
            ? String(AttributedString(localized: "Evenfold, ^[\(newCount) new story](inflect: true)").characters)
            : String(localized: "Evenfold"))
    }
}

/// The single line above the clock: "Evenfold · 3 new stories" or "Evenfold · Daily Fold ready".
struct InlineView: View {
    let entry: SnapshotEntry

    var body: some View {
        Text(text)
    }

    private var text: String {
        guard let snapshot = entry.snapshot else {
            return String(localized: "Evenfold · Open to load today's news")
        }
        let newCount = snapshot.freshNewCount(at: entry.date)
        if newCount > 0 {
            return String(AttributedString(localized: "Evenfold · ^[\(newCount) new story](inflect: true)").characters)
        }
        return String(localized: "Evenfold · Daily Fold ready")
    }
}

/// The Evenfold mark (a circle, its left half filled) drawn for the Lock Screen,
/// in the Lock Screen's own colour (`.primary`), so it fits its monochrome look.
struct WidgetMark: View {
    var size: CGFloat

    var body: some View {
        Circle()
            .strokeBorder(.primary, lineWidth: max(1, size * 0.1))
            .background {
                Circle()
                    .fill(.primary)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: size / 2)
                    }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Small helpers

extension WidgetSnapshot {
    /// "Updated 7h ago" if the snapshot is more than 6 hours old, otherwise `nil`.
    func ageLabel(at date: Date) -> String? {
        let hours = Int(date.timeIntervalSince(updatedAt) / 3600)
        guard hours >= 6 else { return nil }
        return hours < 48
            ? String(localized: "Updated \(hours)h ago")
            : String(localized: "Updated \(updatedAt.formatted(.dateTime.day().month(.abbreviated)))")
    }

    /// The number of new stories, but only while the snapshot itself is under 30 minutes old:
    /// after that, "3 new in the last 30 minutes" wouldn't be true any more.
    func freshNewCount(at date: Date) -> Int {
        date.timeIntervalSince(updatedAt) < 30 * 60 ? newStoriesLast30Min : 0
    }

    /// Sample data for the widget gallery and the previews.
    static let sample = WidgetSnapshot(
        dailyFoldID: "sample",
        neutralHeadline: "Parliament passes the rent cap law",
        category: "Politics",
        outletCount: 7,
        hasBothSides: true,
        newStoriesLast30Min: 3,
        updatedAt: .now
    )
}

// MARK: - Previews (long headline, short headline, no snapshot yet, old snapshot)

private extension SnapshotEntry {
    static let longHeadline = SnapshotEntry(date: .now, snapshot: WidgetSnapshot(
        dailyFoldID: "long",
        neutralHeadline: "Government and unions reach agreement on public sector pay after weeks of talks",
        category: "Economy", outletCount: 11, hasBothSides: true, newStoriesLast30Min: 5, updatedAt: .now
    ))
    static let shortHeadline = SnapshotEntry(date: .now, snapshot: WidgetSnapshot(
        dailyFoldID: "short",
        neutralHeadline: "Rail strike called off",
        category: "Society", outletCount: 4, hasBothSides: false, newStoriesLast30Min: 0, updatedAt: .now
    ))
    static let noSnapshot = SnapshotEntry(date: .now, snapshot: nil)
    static let oldSnapshot = SnapshotEntry(date: .now, snapshot: WidgetSnapshot(
        dailyFoldID: "old",
        neutralHeadline: "Storm warning issued for the west coast",
        category: "Climate", outletCount: 6, hasBothSides: true, newStoriesLast30Min: 2,
        updatedAt: .now.addingTimeInterval(-7 * 3600)
    ))
}

#Preview("Rectangular", as: .accessoryRectangular) {
    EvenfoldWidgets()
} timeline: {
    SnapshotEntry.longHeadline
    SnapshotEntry.shortHeadline
    SnapshotEntry.noSnapshot
    SnapshotEntry.oldSnapshot
}

#Preview("Circular", as: .accessoryCircular) {
    EvenfoldWidgets()
} timeline: {
    SnapshotEntry.longHeadline
    SnapshotEntry.shortHeadline
    SnapshotEntry.noSnapshot
    SnapshotEntry.oldSnapshot
}

#Preview("Inline", as: .accessoryInline) {
    EvenfoldWidgets()
} timeline: {
    SnapshotEntry.longHeadline
    SnapshotEntry.shortHeadline
    SnapshotEntry.noSnapshot
    SnapshotEntry.oldSnapshot
}
