import Foundation

/// A pretend `FoldService` that returns made-up sample stories.
/// Used for SwiftUI previews and testing, so you can work on the design
/// without network or Apple Intelligence. The stories are fictional;
/// the outlet links just go to each outlet's home page.
struct MockFoldService: FoldService {
    var unavailableReason: String? { nil }

    /// Turns each sample Fold into a plain headline, so the list looks like real news.
    func headlines(for country: Country) async throws -> [Article] {
        FoldStory.samples.compactMap { story in
            guard let firstSource = story.sources.first else { return nil }
            return Article(
                id: story.id,
                title: story.headline,
                summary: story.facts.first,
                sourceName: firstSource.name,
                publishedAt: story.publishedAt,
                imageURL: nil,
                articleURL: firstSource.url
            )
        }
    }

    func savedFold(for article: Article) -> FoldStory? {
        nil
    }

    func fold(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> FoldStory {
        // A short pause so the "Folding…" card can be seen in previews.
        try await Task.sleep(for: .seconds(1))
        guard let story = FoldStory.samples.first(where: { $0.id == article.id }) else {
            throw FoldError.couldNotAnalyse(detail: "Sample error from MockFoldService")
        }
        return story
    }
}

// MARK: - Sample data

extension FoldStory {
    /// Five fictional European stories for building and previewing the UI.
    static let samples: [FoldStory] = [
        FoldStory(
            id: "de-heating",
            headline: "Germany sets 2030 deadline for replacing gas boilers in public buildings",
            country: Country.with(code: "de"),
            category: "Energy",
            publishedAt: .now.addingTimeInterval(-45 * 60),
            facts: [
                "The federal cabinet approved the plan on Tuesday.",
                "It covers around 40,000 schools, offices and hospitals.",
                "Buildings must switch to heat pumps or district heating by 2030.",
                "The government has set aside €6 billion to help pay for it.",
            ],
            leftSide: FoldSide(
                label: "Centre-left view",
                summary: "These outlets present the plan as an overdue step towards climate targets. They focus on lower long-term energy bills and on the public sector leading by example.",
                sourceNames: ["Süddeutsche Zeitung", "Der Spiegel"],
                whatsMissing: "The government has set aside €6 billion to help pay for it."
            ),
            rightSide: FoldSide(
                label: "Centre-right view",
                summary: "These outlets focus on the cost and the tight timeline. They highlight warnings from local councils that the funding may not cover the full bill and that installers are already in short supply.",
                sourceNames: ["Frankfurter Allgemeine", "Die Welt"]
            ),
            sources: [
                Source(name: "Süddeutsche Zeitung", link: "https://www.sueddeutsche.de"),
                Source(name: "Der Spiegel", link: "https://www.spiegel.de"),
                Source(name: "Frankfurter Allgemeine", link: "https://www.faz.net"),
                Source(name: "Die Welt", link: "https://www.welt.de"),
            ].compactMap { $0 },
            wordPairs: [
                WordPair(leftWords: "heat pump rollout", rightWords: "boiler ban"),
                WordPair(leftWords: "support package", rightWords: "€6 billion bill"),
                WordPair(leftWords: "overdue step", rightWords: "tight deadline"),
            ],
            inShort: "Germany will require public buildings to replace gas boilers by 2030, with €6 billion set aside to help pay for it.",
            hardTerms: [
                Term(word: "district heating", meaning: "A system that heats many buildings from one central plant through underground pipes."),
                Term(word: "heat pumps", meaning: "Machines that move warmth from the air or ground into a building, using electricity."),
            ]
        ),
        FoldStory(
            id: "fr-pensions",
            headline: "French parliament passes revised pension bill by narrow margin",
            country: Country.with(code: "fr"),
            category: "Politics",
            publishedAt: .now.addingTimeInterval(-2 * 3_600),
            facts: [
                "The bill passed with 289 votes to 281.",
                "The minimum retirement age will rise gradually from 62 to 63.",
                "Workers who started before age 20 can still retire earlier.",
            ],
            leftSide: FoldSide(
                label: "Centre-left view",
                summary: "These outlets focus on how close the vote was and on the unions' plans to protest. They argue the change asks workers to carry most of the cost.",
                sourceNames: ["Le Monde", "Libération"],
                whatsMissing: "Workers who started before age 20 can still retire earlier."
            ),
            rightSide: FoldSide(
                label: "Centre-right view",
                summary: "These outlets describe the vote as a hard-won compromise that keeps the pension system affordable. They stress the protections added for people with long careers.",
                sourceNames: ["Le Figaro", "Les Echos"]
            ),
            sources: [
                Source(name: "Le Monde", link: "https://www.lemonde.fr"),
                Source(name: "Libération", link: "https://www.liberation.fr"),
                Source(name: "Le Figaro", link: "https://www.lefigaro.fr"),
                Source(name: "Les Echos", link: "https://www.lesechos.fr"),
            ].compactMap { $0 },
            wordPairs: [
                WordPair(leftWords: "pension cuts", rightWords: "pension reform"),
                WordPair(leftWords: "forced through", rightWords: "passed"),
                WordPair(leftWords: "workers", rightWords: "taxpayers"),
            ],
            inShort: "France's parliament narrowly passed a revised pension bill, changing when people can retire.",
            hardTerms: [
                Term(word: "pension", meaning: "Regular money paid to people after they stop working, usually because of their age."),
            ]
        ),
        FoldStory(
            id: "es-rentals",
            headline: "Spain caps new holiday rental licences in five major cities",
            country: Country.with(code: "es"),
            category: "Housing",
            publishedAt: .now.addingTimeInterval(-5 * 3_600),
            facts: [
                "The cap applies to Madrid, Barcelona, Valencia, Seville and Málaga.",
                "No new short-term rental licences will be issued for two years.",
                "Existing licences are not affected.",
                "The rule takes effect on 1 January.",
            ],
            leftSide: FoldSide(
                label: "Housing-focused coverage",
                summary: "These outlets frame the cap as relief for local renters priced out of city centres. They quote residents' groups who say tourist flats have emptied whole neighbourhoods.",
                sourceNames: ["El País", "elDiario.es"],
                whatsMissing: "Existing licences are not affected."
            ),
            rightSide: FoldSide(
                label: "Business-focused coverage",
                summary: "These outlets focus on the impact on small owners and the tourism industry. They question whether the cap will actually lower rents, citing mixed results from similar rules elsewhere.",
                sourceNames: ["El Mundo", "Expansión"]
            ),
            sources: [
                Source(name: "El País", link: "https://elpais.com"),
                Source(name: "elDiario.es", link: "https://www.eldiario.es"),
                Source(name: "El Mundo", link: "https://www.elmundo.es"),
                Source(name: "Expansión", link: "https://www.expansion.com"),
            ].compactMap { $0 },
            wordPairs: [
                WordPair(leftWords: "tourist flats", rightWords: "holiday rentals"),
                WordPair(leftWords: "relief for renters", rightWords: "licence freeze"),
            ],
            inShort: "Spain is capping new holiday rental licences in five major cities to ease pressure on housing."
        ),
        FoldStory(
            id: "pl-courts",
            headline: "Poland unveils new process for appointing senior judges",
            country: Country.with(code: "pl"),
            category: "Justice",
            publishedAt: .now.addingTimeInterval(-9 * 3_600),
            facts: [
                "The justice ministry published the draft law on Monday.",
                "A new panel of judges and lawyers would shortlist candidates.",
                "Parliament would still make the final vote.",
            ],
            leftSide: FoldSide(
                label: "Government-aligned view",
                summary: "These outlets present the draft as a way to restore trust in the courts and unlock EU funds. They highlight support from several legal associations.",
                sourceNames: ["Gazeta Wyborcza", "Onet"]
            ),
            rightSide: FoldSide(
                label: "Opposition-aligned view",
                summary: "These outlets argue the draft gives the current government too much say over who sits on the panel. They focus on concerns about judges appointed under the previous rules.",
                sourceNames: ["Rzeczpospolita", "wPolityce"]
            ),
            sources: [
                Source(name: "Gazeta Wyborcza", link: "https://wyborcza.pl"),
                Source(name: "Onet", link: "https://www.onet.pl"),
                Source(name: "Rzeczpospolita", link: "https://www.rp.pl"),
                Source(name: "wPolityce", link: "https://wpolityce.pl"),
            ].compactMap { $0 },
            wordPairs: [
                WordPair(leftWords: "reform", rightWords: "takeover"),
                WordPair(leftWords: "independent panel", rightWords: "political panel"),
            ],
            inShort: "Poland has set out a new process for choosing its most senior judges."
        ),
        FoldStory(
            id: "nl-farming",
            headline: "Dutch government approves plan to reduce livestock near nature reserves",
            country: Country.with(code: "nl"),
            category: "Economy",
            publishedAt: .now.addingTimeInterval(-26 * 3_600),
            facts: [
                "The plan targets farms within 2 km of protected nature areas.",
                "Farmers can sell their farms to the state or switch to fewer animals.",
                "Taking part is voluntary for the first three years.",
            ],
            leftSide: FoldSide(
                label: "Environment-focused coverage",
                summary: "These outlets frame the plan as necessary to meet nitrogen limits and protect nature. They point to court rulings that have stalled housing projects until emissions fall.",
                sourceNames: ["de Volkskrant", "NRC"]
            ),
            rightSide: FoldSide(
                label: "Rural-focused coverage",
                summary: "These outlets focus on farming families and rural towns. They report fears that a voluntary plan could become compulsory and question whether the buy-out prices are fair.",
                sourceNames: ["De Telegraaf", "Boerderij"],
                whatsMissing: "Taking part is voluntary for the first three years."
            ),
            sources: [
                Source(name: "de Volkskrant", link: "https://www.volkskrant.nl"),
                Source(name: "NRC", link: "https://www.nrc.nl"),
                Source(name: "De Telegraaf", link: "https://www.telegraaf.nl"),
                Source(name: "Boerderij", link: "https://www.boerderij.nl"),
            ].compactMap { $0 },
            wordPairs: [
                WordPair(leftWords: "nature protection", rightWords: "farm buy-outs"),
                WordPair(leftWords: "voluntary scheme", rightWords: "forced closures"),
                WordPair(leftWords: "emissions", rightWords: "livelihoods"),
            ],
            inShort: "The Dutch government approved a plan to reduce livestock farming near protected nature reserves."
        ),
    ]
}

private extension Source {
    /// Makes a source from a web address written as text.
    /// Returns `nil` if the text isn't a valid link, so we never force-unwrap.
    init?(name: String, link: String) {
        guard let url = URL(string: link) else { return nil }
        self.init(name: name, url: url)
    }
}
