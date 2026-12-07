import SwiftUI

/// The three ways to see the countries in "How Europe sees it".
/// Saved with `@AppStorage("europeViewStyle")`, so the sheet opens the way it was left.
enum EuropeViewStyle: String, CaseIterable {
    /// One card per country, grouped by region (the original layout).
    case cards
    /// A table: one row per country.
    case compare
    /// Full-width cards to swipe through, one country each.
    case swipe

    var title: LocalizedStringKey {
        switch self {
        case .cards: "Cards"
        case .compare: "Compare"
        case .swipe: "Swipe"
        }
    }

    static let storageKey = "europeViewStyle"
}

extension [CountryCoverage] {
    /// The story's home country first (the one people know), then most articles first.
    func homeFirst(_ homeCode: String) -> [CountryCoverage] {
        sorted { first, second in
            if (first.countryCode == homeCode) != (second.countryCode == homeCode) {
                return first.countryCode == homeCode
            }
            if first.articles.count != second.articles.count {
                return first.articles.count > second.articles.count
            }
            return first.countryName < second.countryName
        }
    }
}

// MARK: - Compare

/// A table with one row per country: Country, Angle, Main concern, Articles.
/// The home country's row comes first and is slightly highlighted. Tapping a row opens
/// that country's full card. When the table is wider than the screen it scrolls sideways,
/// and the Country column stays where it is.
struct EuropeCompareTable: View {
    let countries: [CountryCoverage]
    /// The story's own country, e.g. "gb".
    let homeCode: String
    /// "Where countries differ" from the summary, shown under the table.
    let biggestDifference: String?
    /// Opens a country's full card.
    let onOpen: (CountryCoverage) -> Void

    // Column widths. "Main concern" takes whatever room is left, but never less than 140 pt.
    private let countryWidth: CGFloat = 104
    private let angleWidth: CGFloat = 96
    private let articlesWidth: CGFloat = 60
    private let spacing: CGFloat = 12
    private let rowPadding: CGFloat = 12

    /// How wide the table's box is on screen, to work out the "Main concern" column.
    @State private var availableWidth: CGFloat = 0

    private var concernWidth: CGFloat {
        let others = countryWidth + angleWidth + articlesWidth + spacing * 3 + rowPadding * 2
        return max(140, availableWidth - others)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow
                    ForEach(countries) { country in
                        Divider().overlay(EvenfoldTheme.separator)
                        row(country)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
            .background(EvenfoldTheme.card)
            .clipShape(EvenfoldTheme.cardShape)

            // e.g. "Biggest difference: Germany focuses on the political race, Ireland on housing."
            if let biggestDifference {
                Text("**Biggest difference:** \(biggestDifference)")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            pinned(Text("Country"), background: EvenfoldTheme.card)
            Text("Angle").frame(width: angleWidth, alignment: .leading)
            Text("Main concern").frame(width: concernWidth, alignment: .leading)
            Text("Articles").frame(width: articlesWidth, alignment: .trailing)
        }
        .evenfoldSectionLabel()
        .lineLimit(1)
        .padding(rowPadding)
        .accessibilityHidden(true)
    }

    /// One country's row. VoiceOver reads it as one sentence,
    /// e.g. "France, angle Politics, main concern party leadership, 3 articles".
    private func row(_ country: CountryCoverage) -> some View {
        let isHome = country.countryCode == homeCode
        let background = isHome ? EvenfoldTheme.cardInner : EvenfoldTheme.card
        return Button {
            onOpen(country)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: spacing) {
                pinned(
                    Text(country.countryName)
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary),
                    background: background
                )
                Text(country.angle ?? "–")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .frame(width: angleWidth, alignment: .leading)
                Text(country.mainConcern ?? "–")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .frame(width: concernWidth, alignment: .leading)
                Text(verbatim: "\(country.articles.count)")
                    .font(EvenfoldTheme.Fonts.meta.monospacedDigit())
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .frame(width: articlesWidth, alignment: .trailing)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(rowPadding)
            .background(background)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySentence(country))
        .accessibilityHint("Opens \(country.countryName)'s card")
        .accessibilityAddTraits(.isButton)
    }

    /// The Country cell: it stays in place while the rest of the row scrolls sideways under it.
    private func pinned(_ content: some View, background: Color) -> some View {
        content
            .frame(width: countryWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            // Covers the cells sliding underneath (with a little extra room on the left).
            .background(background.padding(.leading, -rowPadding).padding(.trailing, -spacing / 2))
            // Moves the cell right by exactly as much as the table has scrolled left.
            .visualEffect { content, geometry in
                content.offset(x: max(0, -geometry.frame(in: .scrollView).minX + rowPadding))
            }
            .zIndex(1)
    }

    private func accessibilitySentence(_ country: CountryCoverage) -> String {
        var parts = [country.countryName]
        if let angle = country.angle { parts.append(String(localized: "angle \(angle)")) }
        if let concern = country.mainConcern { parts.append(String(localized: "main concern \(concern)")) }
        parts.append(String(AttributedString(localized: "^[\(country.articles.count) article](inflect: true)").characters))
        return parts.joined(separator: ", ")
    }
}

// MARK: - Swipe

/// Full-width cards, one country each, to swipe through sideways (with page dots underneath).
/// The home country is the first card, so you start with what you know and swipe to see how others differ.
/// A light haptic plays on each swipe.
struct EuropeSwipeCards: View {
    let countries: [CountryCoverage]
    /// The card on screen (its country code). Set from outside to jump to a country.
    @Binding var current: String?
    /// Opens a country's full card (for "2 articles ›").
    let onOpen: (CountryCoverage) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(countries) { country in
                        SwipeCountryCard(country: country) { onOpen(country) }
                            // All cards as tall as the tallest one.
                            .frame(maxHeight: .infinity, alignment: .top)
                            // Each card is exactly as wide as the screen's content.
                            .containerRelativeFrame(.horizontal)
                            .id(country.countryCode)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .sensoryFeedback(.impact(weight: .light), trigger: current)

            pageDots
        }
        // Starts on the first card (the home country).
        .onAppear {
            if current == nil || !countries.contains(where: { $0.countryCode == current }) {
                current = countries.first?.countryCode
            }
        }
    }

    /// A dot per country; the current one is filled. Tapping a dot goes to that card.
    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(countries) { country in
                let isCurrent = country.countryCode == current
                Circle()
                    .fill(isCurrent ? EvenfoldTheme.textPrimary : EvenfoldTheme.separator)
                    .frame(width: 7, height: 7)
                    .padding(4)
                    .contentShape(.rect)
                    .onTapGesture {
                        // With Reduce Motion on, jump straight there instead of sliding.
                        withAnimation(reduceMotion ? nil : EvenfoldTheme.Motion.standard) {
                            current = country.countryCode
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        // VoiceOver: one adjustable element, "Card 2 of 5, Germany". Swipe up or down to move.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Country card")
        .accessibilityValue(pageDescription)
        .accessibilityAdjustableAction { direction in
            guard let index = countries.firstIndex(where: { $0.countryCode == current }) else { return }
            let next = direction == .increment ? index + 1 : index - 1
            if countries.indices.contains(next) {
                current = countries[next].countryCode
            }
        }
    }

    private var pageDescription: String {
        guard let index = countries.firstIndex(where: { $0.countryCode == current }) else { return "" }
        return String(localized: "\(index + 1) of \(countries.count), \(countries[index].countryName)")
    }
}

/// One country in Swipe: its name, angle, how its outlets framed the story,
/// what only they mention, why it matters there, and "2 articles ›".
private struct SwipeCountryCard: View {
    let country: CountryCoverage
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Text(country.countryName)
                    .font(.title2.bold())
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let angle = country.angle {
                    AngleTag(angle: angle)
                }
            }

            // Without Apple Intelligence: the outlets' own description instead.
            if let framing = country.framing ?? country.excerpt {
                part("How they framed it", framing)
            }
            if let onlyHere = country.onlyHere {
                part("Only here", onlyHere)
            }
            if let whyItMatters = country.whyItMatters {
                part("Why it matters there", whyItMatters)
            }

            Spacer(minLength: 0)

            Button(action: onOpen) {
                Text("^[\(country.articles.count) article](inflect: true) \(Image(systemName: "chevron.right"))")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows \(country.countryName)'s articles")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .evenfoldCard()
        // For the UI test (EvenfoldUITests).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("europe-country-card")
    }

    /// A small label with its text underneath, e.g. "ONLY HERE" and one sentence.
    private func part(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Text(title)
                .evenfoldSectionLabel()
            Text(text)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Previews

#Preview("Compare") {
    ScrollView {
        EuropeCompareTable(
            countries: fiveCountrySample.countries.homeFirst("gb"),
            homeCode: "gb",
            biggestDifference: fiveCountrySample.summary?.differences,
            onOpen: { _ in }
        )
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}

#Preview("Swipe") {
    @Previewable @State var current: String?
    ScrollView {
        EuropeSwipeCards(
            countries: fiveCountrySample.countries.homeFirst("gb"),
            current: $current,
            onOpen: { _ in }
        )
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}
