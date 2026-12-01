import SwiftUI
import SwiftData
import Charts

/// "Your Reading" (opened from Settings › News): a simple, neutral look at this month's Folds
/// and your answers. All the data comes from SwiftData on this device.
struct YourReadingView: View {
    /// Every saved reading, newest first. SwiftData keeps this list up to date.
    @Query(sort: \FoldReading.readAt, order: .reverse) private var readings: [FoldReading]

    /// One bar in the chart: an answer and how many times it was picked.
    struct TakeCount: Identifiable {
        let take: Take
        let count: Int
        var id: Take { take }
    }

    // MARK: Numbers for this month

    /// Readings since the 1st of this month.
    private var thisMonth: [FoldReading] {
        let startOfMonth = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .distantPast
        return readings.filter { $0.readAt >= startOfMonth }
    }

    /// How many of this month's Folds had both sides looked at.
    private var bothSidesCount: Int {
        thisMonth.filter(\.viewedBothSides).count
    }

    /// One count per answer, including zeros, so the chart always shows the same four bars.
    private var takeCounts: [TakeCount] {
        Take.allCases.map { take in
            TakeCount(take: take, count: thisMonth.filter { $0.take == take }.count)
        }
    }

    private var hasAnyTakes: Bool {
        takeCounts.contains { $0.count > 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    GroupLabel("This month")
                    // Side by side if they fit, stacked at large text sizes.
                    ViewThatFits {
                        HStack(spacing: EvenfoldTheme.gapMedium) { statTiles }
                        VStack(spacing: EvenfoldTheme.gapMedium) { statTiles }
                    }
                }

                takesSection

                Label("Saved only on this device. Evenfold never sends it anywhere.", systemImage: "lock")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapHuge)
        }
        .evenfoldScreen()
        .navigationTitle("Your Reading")
    }

    // MARK: - Numbers

    @ViewBuilder
    private var statTiles: some View {
        statTile(value: thisMonth.count, title: "Folds read")
        statTile(value: bothSidesCount, title: "Both sides looked at")
    }

    /// A big number with a short label underneath.
    private func statTile(value: Int, title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Text(value, format: .number)
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Text(title)
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }
        .evenfoldCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Chart

    /// A white bar for each answer: one colour for every bar, so no answer looks "better".
    private var takesSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Your takes this month")

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                Text("A simple count of your answers to \u{201C}Where do you stand?\u{201D}. There's no right mix.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if hasAnyTakes {
                    Chart(takeCounts) { item in
                        BarMark(
                            x: .value("Answer", item.take.shortTitle),
                            y: .value("Folds", item.count),
                            width: .ratio(0.5)
                        )
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .cornerRadius(EvenfoldTheme.gapTiny)
                        // The number above each bar, so you don't need to read an axis.
                        .annotation(position: .top) {
                            Text(item.count, format: .number)
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textSecondary)
                        }
                        // VoiceOver reads e.g. "Somewhere between, 3 Folds".
                        .accessibilityLabel(item.take.title)
                        .accessibilityValue("\(item.count) Folds")
                    }
                    // The numbers are written on the bars, so the side axis isn't needed.
                    .chartYAxis(.hidden)
                    .frame(height: 200)
                } else {
                    Text("Answer \u{201C}Where do you stand?\u{201D} at the bottom of a Fold to see your takes here.")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                }
            }
            .evenfoldCard()
        }
    }
}

#Preview("Your Reading") {
    // Temporary storage with a few made-up readings, so the chart has something to show.
    let container = try! ModelContainer(for: FoldReading.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let takes: [Take?] = [.left, .between, .between, .right, .notSure, .between, nil]
    for (index, take) in takes.enumerated() {
        let reading = FoldReading(storyID: "sample-\(index)", headline: "Sample story \(index)")
        reading.viewedLeft = true
        reading.viewedRight = index.isMultiple(of: 2)
        reading.take = take
        container.mainContext.insert(reading)
    }
    return NavigationStack {
        YourReadingView()
    }
    .modelContainer(container)
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
}
