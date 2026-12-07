import SwiftUI

/// A link to open in Safari Reader (for `fullScreenCover(item:)`).
struct ReaderLink: Identifiable {
    let url: URL
    var id: URL { url }
}

/// "More headlines" at the bottom of Today: stories that won't get a Fold (mostly covered by just
/// one outlet). Closed at first; tap the header to open it. Each row shows the outlet, the headline
/// and the time, and opens the article in Safari Reader. No "Folding soon" here.
struct MoreHeadlinesSection: View {
    let headlines: [ServerHeadline]
    /// Opens an article in Safari Reader.
    let onOpen: (URL) -> Void

    /// Closed at first, so it doesn't push "You're all caught up" far down (open for countries without Folds).
    @State private var isOpen: Bool

    init(headlines: [ServerHeadline], startsOpen: Bool = false, onOpen: @escaping (URL) -> Void) {
        self.headlines = headlines
        self.onOpen = onOpen
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            Button {
                withAnimation(EvenfoldTheme.Motion.standard) { isOpen.toggle() }
            } label: {
                HStack {
                    Text("More headlines")
                        .font(EvenfoldTheme.Fonts.headline)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    Text(verbatim: "\(headlines.count)")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .accessibilityHint("Stories that don't have a Fold")

            if isOpen {
                CardGroup(cornerRadius: 22, isLazy: true) {
                    ForEach(headlines) { headline in
                        if let url = URL(string: headline.link) {
                            Button {
                                onOpen(url)
                            } label: {
                                StoryRow(
                                    headline: headline.headline,
                                    meta: headline.outlet,
                                    showsChevron: false,
                                    publishedAt: headline.date
                                )
                            }
                            .buttonStyle(.evenfoldRow)
                            .accessibilityHint("Opens the article")
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }
}
