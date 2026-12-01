import SwiftUI

/// How long ago a story was published, shown on the right of a story row:
/// "12m" under an hour, "3h" under a day, then "Yesterday" or the date ("28 Nov").
///
/// - Under 30 minutes: a white capsule with bold black text (it's fresh). In light mode the
///   colours swap (black capsule, white text), like the white "Unfold" button.
/// - 30–60 minutes: a grey capsule with white text (black text in light mode).
/// - Older: plain grey text.
///
/// It redraws itself every minute (`TimelineView(.everyMinute)`), so "12m" becomes "13m"
/// on its own while the screen is open. VoiceOver reads it in full, e.g. "12 minutes ago".
struct TimeLabel: View {
    let date: Date
    /// True when the feed gave no date and this is when Evenfold first saw the story.
    var isEstimated = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let style = TimeLabel.style(for: date, now: context.date)
            Text(verbatim: (isEstimated ? "~" : "") + TimeLabel.text(for: date, now: context.date))
                .font(.caption.weight(style == .fresh ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(style.textColour)
                .padding(.horizontal, style.hasCapsule ? 7 : 0)
                .padding(.vertical, style.hasCapsule ? 2 : 0)
                .background {
                    if style.hasCapsule {
                        Capsule().fill(style.capsuleColour)
                    }
                }
                .accessibilityLabel(TimeLabel.spokenText(for: date, now: context.date, isEstimated: isEstimated))
        }
    }

    // MARK: - What it says

    /// "12m", "3h", "Yesterday" or "28 Nov".
    static func text(for date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return String(localized: "Now") }
        if minutes < 60 { return String(localized: "\(minutes)m") }
        if minutes < 24 * 60 { return String(localized: "\(minutes / 60)h") }
        if let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: now),
           Calendar.current.isDate(date, inSameDayAs: dayBefore) {
            return String(localized: "Yesterday")
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// What VoiceOver says, e.g. "12 minutes ago", "about 3 hours ago", "Yesterday".
    static func spokenText(for date: Date, now: Date, isEstimated: Bool) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        let spoken: String
        if minutes < 1 {
            spoken = String(localized: "Just now")
        } else if minutes < 60 {
            // The same number as the label ("29m" is "29 minutes ago", never rounded up to 30).
            spoken = String(AttributedString(localized: "^[\(minutes) minute](inflect: true) ago").characters)
        } else if minutes < 24 * 60 {
            spoken = String(AttributedString(localized: "^[\(minutes / 60) hour](inflect: true) ago").characters)
        } else {
            spoken = text(for: date, now: now) == String(localized: "Yesterday")
                ? String(localized: "Yesterday")
                : date.formatted(.dateTime.day().month(.wide))
        }
        return isEstimated ? String(localized: "About \(spoken)") : spoken
    }

    // MARK: - How it looks

    enum Style: Equatable {
        /// Under 30 minutes.
        case fresh
        /// 30–60 minutes.
        case recent
        /// An hour or more.
        case older

        var hasCapsule: Bool { self != .older }

        var textColour: Color {
            switch self {
            case .fresh: EvenfoldTheme.buttonPrimaryText
            case .recent: EvenfoldTheme.textPrimary
            case .older: EvenfoldTheme.textSecondary
            }
        }

        var capsuleColour: Color {
            switch self {
            case .fresh: EvenfoldTheme.buttonPrimary
            // Apple's grey fill: rgb(120, 120, 128) at 32%.
            case .recent: Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.32)
            case .older: .clear
            }
        }
    }

    static func style(for date: Date, now: Date) -> Style {
        let minutes = now.timeIntervalSince(date) / 60
        if minutes < 30 { return .fresh }
        if minutes < 60 { return .recent }
        return .older
    }
}

#Preview("TimeLabel") {
    VStack(alignment: .trailing, spacing: EvenfoldTheme.gapMedium) {
        TimeLabel(date: .now.addingTimeInterval(-5 * 60))
        TimeLabel(date: .now.addingTimeInterval(-25 * 60))
        TimeLabel(date: .now.addingTimeInterval(-45 * 60))
        TimeLabel(date: .now.addingTimeInterval(-3 * 60 * 60))
        TimeLabel(date: .now.addingTimeInterval(-26 * 60 * 60))
        TimeLabel(date: .now.addingTimeInterval(-4 * 24 * 60 * 60))
        TimeLabel(date: .now.addingTimeInterval(-12 * 60), isEstimated: true)
    }
    .padding(EvenfoldTheme.screenPadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}
