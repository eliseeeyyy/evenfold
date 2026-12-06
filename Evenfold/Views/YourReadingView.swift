import SwiftUI
import SwiftData

/// "Your Reading" (opened from Settings › News): a simple, neutral look at this month's Folds.
/// All the data comes from SwiftData on this device.
struct YourReadingView: View {
    /// Every saved reading, newest first. SwiftData keeps this list up to date.
    @Query(sort: \FoldReading.readAt, order: .reverse) private var readings: [FoldReading]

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
}

#Preview("Your Reading") {
    // Temporary storage with a few made-up readings, so the numbers have something to show.
    let container = try! ModelContainer(for: FoldReading.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    for index in 0..<7 {
        let reading = FoldReading(storyID: "sample-\(index)", headline: "Sample story \(index)")
        reading.viewedLeft = true
        reading.viewedRight = index.isMultiple(of: 2)
        container.mainContext.insert(reading)
    }
    return NavigationStack {
        YourReadingView()
    }
    .modelContainer(container)
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
}
