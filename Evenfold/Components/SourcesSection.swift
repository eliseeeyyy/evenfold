import SwiftUI

/// The "Sources" list used on every Fold (and on each country in "How Europe sees it").
///
/// Closed (the default): one rounded row with the outlet names, "4 sources" and a chevron.
/// Open: one row per article with the outlet's name, a lean dot, its own headline and an arrow
/// that opens the article in Safari (Reader mode when possible).
/// Sources are sorted left side first, then centre, then right side, so the framings are easy to compare.
/// Whether it's open is remembered between screens and launches.
struct SourcesSection: View {
    let sources: [Source]
    /// The title above the list. `nil` hides it (e.g. inside a country card).
    var title: LocalizedStringKey? = "Sources"
    /// The row colour. Use `EvenfoldTheme.cardInner` when the section sits inside a card.
    var background: Color = EvenfoldTheme.card

    /// Whether the list is open. Shared by every Sources list, closed at first.
    @AppStorage("foldSourcesExpanded") private var isExpanded = false
    /// The article being read. Setting it opens it in Safari.
    @State private var openArticle: Source?
    /// The outlet chosen with "About this outlet". Setting it opens the source info sheet.
    @State private var infoSource: Source?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The sources, left side first, then centre, then right side (unknown leans last).
    /// Sources on the same side keep their original order.
    private var sortedSources: [Source] {
        sources.enumerated()
            .sorted { first, second in
                let firstRank = Self.sideRank(of: first.element.name)
                let secondRank = Self.sideRank(of: second.element.name)
                return firstRank == secondRank ? first.offset < second.offset : firstRank < secondRank
            }
            .map(\.element)
    }

    /// Each outlet's name once, in the sorted order, e.g. ["The Guardian", "BBC News", "Daily Mail"].
    private var outletNames: [String] {
        var seen = Set<String>()
        return sortedSources.map(\.name).filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            if let title {
                GroupLabel(title)
            }

            CardGroup(background: background) {
                toggleRow

                if isExpanded {
                    ForEach(sortedSources) { source in
                        sourceRow(source)
                    }
                    .transition(.opacity)
                }
            }
        }
        .fullScreenCover(item: $openArticle) { source in
            SafariView(url: source.url)
                .ignoresSafeArea()
        }
        .sheet(item: $infoSource) { source in
            SourceInfoSheet(source: source)
                .evenfoldSheet()
        }
    }

    // MARK: - Rows

    /// The row that opens and closes the list. The outlet names only show while it's closed.
    private var toggleRow: some View {
        Button {
            withAnimation(reduceMotion ? EvenfoldTheme.Motion.reduced : .spring(duration: 0.4, bounce: 0.2)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: EvenfoldTheme.gapMedium) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("^[\(sources.count) source](inflect: true)")
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    if !isExpanded {
                        Text(verbatim: outletNames.joined(separator: ", "))
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, EvenfoldTheme.cardPadding)
            .padding(.vertical, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.evenfoldRow)
        .accessibilityValue(isExpanded ? Text("Expanded") : Text(verbatim: outletNames.joined(separator: ", ")))
        .accessibilityHint(isExpanded ? "Hides the sources" : "Shows each source's headline")
    }

    /// One article: the outlet's name and lean dot, its headline, and an arrow.
    /// Without a web link it's shown as plain text (no arrow, not tappable).
    /// Press and hold for facts about the outlet.
    @ViewBuilder
    private func sourceRow(_ source: Source) -> some View {
        if Self.hasWebLink(source) {
            Button {
                openArticle = source
            } label: {
                rowContent(source, showsArrow: true)
            }
            .buttonStyle(.evenfoldRow)
            .accessibilityHint("Opens the article")
            .contextMenu { aboutButton(source) }
        } else {
            rowContent(source, showsArrow: false)
                .accessibilityElement(children: .combine)
                .contextMenu { aboutButton(source) }
        }
    }

    private func rowContent(_ source: Source, showsArrow: Bool) -> some View {
        HStack(spacing: EvenfoldTheme.gapMedium) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    Text(source.name)
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    LeanSideDot(sourceName: source.name)
                    // An article in another language: a small tag, e.g. "DE".
                    if let language = source.language, language != "en" {
                        Text(verbatim: language.uppercased())
                            .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(EvenfoldTheme.separator, lineWidth: 1))
                            .accessibilityLabel(Locale.current.localizedString(forLanguageCode: language) ?? language)
                    }
                }
                // The outlet's own headline, or its website when the headline isn't known.
                if let headline = source.title ?? source.url.host()?.replacing("www.", with: "") {
                    Text(headline)
                        .font(.subheadline)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if showsArrow {
                Image(systemName: "arrow.up.right")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .padding(.vertical, 14)
        .contentShape(.rect)
    }

    private func aboutButton(_ source: Source) -> some View {
        Button("About \(source.name)", systemImage: "info.circle") {
            infoSource = source
        }
    }

    // MARK: - Helpers

    /// True when the source links to a web page Safari can open (http or https).
    static func hasWebLink(_ source: Source) -> Bool {
        ["http", "https"].contains(source.url.scheme?.lowercased() ?? "")
    }

    /// The outlet's lean: its independent rating if it has one, otherwise the lean
    /// the app's feeds use (`RSSFeeds.json`). `.unknown` if neither knows the outlet.
    static func lean(of outlet: String) -> Lean {
        if let info = SourceDirectory.info(for: outlet), info.hasRating {
            return info.lean
        }
        return switch RSSFeeds.lean(of: outlet) {
        case .left: .left
        case .centreLeft: .centreLeft
        case .centre: .centre
        case .centreRight: .centreRight
        case .right: .right
        case .unknown: .unknown
        }
    }

    /// 0 for the left side, 1 for centre, 2 for the right side, 3 for unknown.
    private static func sideRank(of outlet: String) -> Int {
        switch lean(of: outlet) {
        case .left, .centreLeft: 0
        case .centre: 1
        case .centreRight, .right: 2
        case .unknown: 3
        }
    }
}

/// One small dot next to a source name: ● left side, ◐ centre, ○ right side.
/// Shows nothing when the outlet's lean isn't known.
struct LeanSideDot: View {
    let sourceName: String

    var body: some View {
        let lean = SourcesSection.lean(of: sourceName)
        if let symbol = symbol(for: lean) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .accessibilityLabel("Lean: \(lean.title)")
        }
    }

    private func symbol(for lean: Lean) -> String? {
        switch lean {
        case .left, .centreLeft: "circle.fill"
        case .centre: "circle.lefthalf.filled"
        case .centreRight, .right: "circle"
        case .unknown: nil
        }
    }
}

// MARK: - Previews

/// Sample sources from every side (and one without a web link), for previews.
private let previewSources = [
    Source(name: "Daily Mail", url: URL(string: "https://www.dailymail.co.uk/a")!, title: "Families face £3,000 bill as boiler ban looms"),
    Source(name: "BBC News", url: URL(string: "https://www.bbc.co.uk/news/b")!, title: "Gas boilers to be phased out in public buildings by 2030"),
    Source(name: "The Guardian", url: URL(string: "https://www.theguardian.com/c")!, title: "Heat pump plan is a long-overdue step towards net zero"),
    Source(name: "Local Paper", url: URL(string: "about:blank")!, title: "Council reacts to boiler plan"),
]

#Preview("Sources · closed") {
    SourcesSection(sources: previewSources)
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
        .defaultAppStorage(UserDefaults(suiteName: "preview-closed")!)
}

#Preview("Sources · open (sorted, one without a link)") {
    let defaults = UserDefaults(suiteName: "preview-open")!
    defaults.set(true, forKey: "foldSourcesExpanded")
    return SourcesSection(sources: previewSources)
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
        .defaultAppStorage(defaults)
}

#Preview("Sources · one source") {
    let defaults = UserDefaults(suiteName: "preview-open")!
    defaults.set(true, forKey: "foldSourcesExpanded")
    return SourcesSection(sources: [previewSources[1]])
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
        .defaultAppStorage(defaults)
}
