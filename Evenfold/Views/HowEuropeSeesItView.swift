import SwiftUI

/// "How Europe sees it": an "Across Europe" comparison, then one card per country showing
/// how its English-language outlets frame the story, plus a strip of which countries covered it.
struct HowEuropeSeesItView: View {
    let story: FoldStory
    @State var model = HowEuropeViewModel()

    /// The article open in Safari, if any.
    @State private var openArticle: CoverageArticle?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                    Text(story.headline)
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    coverageStrip

                    content

                    Text("Summarised on-device · Based on English-language outlets in each country")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, EvenfoldTheme.screenPadding)
                .padding(.bottom, EvenfoldTheme.gapHuge)
            }
            .evenfoldScreen()
            .navigationTitle("How Europe Sees It")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        dismiss()
                    }
                }
            }
            // Each new country card fades in.
            .animation(EvenfoldTheme.Motion.standard, value: model.countries)
            .animation(EvenfoldTheme.Motion.standard, value: model.phase)
            .fullScreenCover(item: $openArticle) { article in
                SafariView(url: article.url)
                    .ignoresSafeArea()
            }
            .task {
                await model.load(for: story)
            }
        }
    }

    // MARK: - Coverage strip

    /// Every country Evenfold checks, as small capsules (DE, FR, PL…).
    /// White for countries that covered the story, grey for the rest.
    private var coverageStrip: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(EuropeSourceDirectory.countryCodes, id: \.self) { code in
                let isCovered = model.coveredCountryCodes.contains(code)
                Text(code.uppercased())
                    .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                    .monospaced()
                    .foregroundStyle(isCovered ? EvenfoldTheme.buttonPrimaryText : EvenfoldTheme.textTertiary)
                    .frame(minWidth: 40, minHeight: 24)
                    .background(isCovered ? EvenfoldTheme.buttonPrimary : EvenfoldTheme.cardInner, in: .capsule)
            }
        }
        // VoiceOver reads one sentence instead of every capsule.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stripDescription)
    }

    /// e.g. "Coverage from Germany, Ireland and Spain".
    private var stripDescription: String {
        let names = EuropeSourceDirectory.countryCodes
            .filter { model.coveredCountryCodes.contains($0) }
            .map { Country.with(code: $0).name }
        guard !names.isEmpty else { return String(localized: "No coverage found yet") }
        return String(localized: "Coverage from \(names.formatted(.list(type: .and)))")
    }

    // MARK: - Cards

    @ViewBuilder
    private var content: some View {
        // Not covered elsewhere: say clearly that the cards are about the wider topic.
        if let topic = model.widerTopic {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Label("Not covered outside \(story.country.name) yet", systemImage: "info.circle")
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                Text("Here's how outlets across Europe are covering the wider topic instead:")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(topic)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }
            .evenfoldCard()
            .transition(.opacity)
        }

        // What every country shares, and where they differ (written last, shown first).
        if let comparison = model.comparison {
            ComparisonCard(comparison: comparison)
                .transition(.opacity)
        }

        // Apple Intelligence isn't available (or couldn't analyse this story): say so,
        // and show what each country's outlets say in their own words instead.
        if (!model.isAnalysed || model.someAnalysisFailed), !model.countries.isEmpty {
            Label(
                model.isAnalysed
                    ? "Apple Intelligence couldn't analyse some of this coverage, so those countries show what their outlets say in their own words."
                    : "Apple Intelligence isn't available, so each country shows what its outlets say in their own words.",
                systemImage: "info.circle"
            )
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        // The cards that are ready, most articles first.
        ForEach(model.countries) { country in
            CountryCard(country: country) { article in
                openArticle = article
            }
            .transition(.opacity)
        }

        switch model.phase {
        case .idle, .searching:
            progressRow(String(localized: "Searching outlets across Europe…"))

        case .searchingTopic:
            progressRow(String(localized: "Not covered elsewhere yet. Looking at the wider topic…"))

        case .analysing(let countryName):
            progressRow(String(localized: "Analysing coverage from \(countryName)…"))

        case .comparing:
            progressRow(String(localized: "Comparing countries…"))

        case .done:
            EmptyView()

        case .notEnoughCoverage:
            messageCard(String(localized: "Not enough coverage across Europe yet. Check back later.\n\nNo English-language outlets outside \(story.country.name) have covered this story or its wider topic in the last few days. Evenfold checks \(EuropeSourceDirectory.countryCodes.count) countries."))
        }
    }

    /// A spinner with a short line about what's happening.
    private func progressRow(_ text: String) -> some View {
        HStack(spacing: EvenfoldTheme.gapSmall) {
            ProgressView()
            Text(text)
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, EvenfoldTheme.gapTiny)
    }

    /// A card with a single message, e.g. "Not enough coverage…".
    private func messageCard(_ text: String) -> some View {
        Text(text)
            .font(EvenfoldTheme.Fonts.body)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .evenfoldCard()
    }
}

/// "Across Europe": what every country reports, and where their framing differs.
private struct ComparisonCard: View {
    let comparison: EuropeComparison

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            Text("Across Europe")
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            Text("Everyone reports")
                .evenfoldSectionLabel()
                .padding(.top, EvenfoldTheme.gapTiny)
            Text(comparison.commonGround)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if !comparison.differences.isEmpty {
                Text("Where they differ")
                    .evenfoldSectionLabel()
                    .padding(.top, EvenfoldTheme.gapSmall)
                ForEach(comparison.differences, id: \.self) { difference in
                    HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
                        Text(verbatim: "–")
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                        Text(difference)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(EvenfoldTheme.Fonts.body)
                }
            }
        }
        .evenfoldCard()
        .accessibilityElement(children: .combine)
    }
}

/// One country: its name in bold, the outlets, what they focus on, how they frame it,
/// any local angle, and a "Read" link per article.
private struct CountryCard: View {
    let country: CountryCoverage
    /// Opens an article in Safari.
    let onRead: (CoverageArticle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            VStack(alignment: .leading, spacing: 2) {
                Text(country.countryName)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(country.outlets.joined(separator: " · "))
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }

            // e.g. "FOCUS · HOUSING COSTS"
            if let focus = country.focus {
                Text("Focus · \(focus)")
                    .evenfoldSectionLabel()
                    .padding(.top, EvenfoldTheme.gapTiny)
            }

            if let framing = country.framing {
                Text(framing)
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // No analysis: show the outlets' own description of the story instead.
            if country.framing == nil {
                if let lead = country.articles.first {
                    Text("Leads with “\(lead.title)”")
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let excerpt = country.excerpt {
                    Text(excerpt)
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // How they connect it to their own country, when they do.
            if let localAngle = country.localAngle {
                Label(localAngle, systemImage: "mappin.and.ellipse")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // One "Read" link per article.
            VStack(spacing: 0) {
                ForEach(country.articles) { article in
                    Button {
                        onRead(article)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapMedium) {
                            Text(article.title)
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textSecondary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                            Label("Read", systemImage: "arrow.up.right")
                                .labelStyle(.titleAndIcon)
                                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                                .fixedSize()
                        }
                        .padding(.vertical, EvenfoldTheme.gapSmall)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Read \(article.title), \(article.outlet)")
                }
            }
            .padding(.top, EvenfoldTheme.gapTiny)
        }
        .evenfoldCard()
    }
}

#Preview("How Europe sees it") {
    let sample = EuropeAnalysis(
        countries: [
            CountryCoverage(
                countryCode: "de", countryName: "Germany", outlets: ["DW", "The Local Germany"],
                focus: "Rise of the right",
                framing: "German outlets focus on the right-wing bloc's chances and what a change of government could mean for Europe.",
                localAngle: nil,
                articles: [
                    CoverageArticle(title: "Spain goes to the polls as right-wing bloc eyes victory", outlet: "DW", url: URL(string: "https://www.dw.com/en/a")!),
                    CoverageArticle(title: "What Spain's vote means for Berlin", outlet: "The Local Germany", url: URL(string: "https://www.thelocal.de/b")!),
                ]
            ),
            CountryCoverage(
                countryCode: "ie", countryName: "Ireland", outlets: ["RTÉ"],
                focus: "Housing costs",
                framing: "Irish coverage puts housing at the centre, describing it as the issue that dominated the campaign.",
                localAngle: "It draws a comparison with Ireland's own housing debate.",
                articles: [CoverageArticle(title: "Spaniards vote in national election dominated by housing", outlet: "RTÉ", url: URL(string: "https://www.rte.ie/news/c")!)]
            ),
            CountryCoverage(
                countryCode: "gb", countryName: "United Kingdom", outlets: ["BBC News"],
                focus: "A tight race",
                framing: "British outlets frame the vote as a close contest for the prime minister.",
                localAngle: nil,
                articles: [CoverageArticle(title: "Spaniards vote in general election with PM in tight race", outlet: "BBC News", url: URL(string: "https://www.bbc.co.uk/news/d")!)]
            ),
        ],
        comparison: EuropeComparison(
            commonGround: "Outlets in every country report that Spain is holding a closely watched general election.",
            differences: [
                "Germany focuses on the right-wing bloc, while Ireland focuses on housing.",
                "The United Kingdom frames it mainly as a close race for the prime minister.",
            ]
        ),
        isAnalysed: true
    )
    HowEuropeSeesItView(story: FoldStory.samples[0], model: .preview(sample))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Not enough coverage") {
    HowEuropeSeesItView(story: FoldStory.samples[1], model: .preview(EuropeAnalysis(countries: [], comparison: nil, isAnalysed: true)))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Wider topic") {
    let sample = EuropeAnalysis(
        countries: [
            CountryCoverage(
                countryCode: "ie", countryName: "Ireland", outlets: ["RTÉ"],
                focus: "Irish players",
                framing: "Irish coverage of snooker centres on how Irish players are faring in the current tournament.",
                localAngle: nil,
                articles: [CoverageArticle(title: "Irish hopes rest on Murphy at UK Championship", outlet: "RTÉ", url: URL(string: "https://www.rte.ie/sport/a")!)]
            ),
        ],
        comparison: nil,
        isAnalysed: true,
        widerTopic: "Professional snooker"
    )
    HowEuropeSeesItView(story: FoldStory.samples[0], model: .preview(sample))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
