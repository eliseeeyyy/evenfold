import Foundation

/// A free RSS news feed from one outlet.
nonisolated struct RSSFeed: Sendable {
    /// What kind of stories a feed has, which decides where it's used.
    enum Kind: Sendable {
        /// Only home news about the country (e.g. "BBC News – UK"). Used for headlines.
        case home
        /// Home and world news mixed, but each story's link or category says which section
        /// it's from, so world stories can be filtered out. Used for headlines and searches.
        case mixed
        /// Home and world news mixed, with no way to tell them apart.
        /// Only used for searches (finding other coverage), never for a country's headlines.
        case searchOnly
    }

    let outlet: String
    let url: URL
    let kind: Kind
}

/// The free RSS feeds Evenfold uses when NewsData's allowance runs out.
/// They need no API key and have no daily limit.
/// To add an outlet, add a line here: its name, its feed address, and its kind.
nonisolated enum RSSFeeds {

    /// Feeds by country code, e.g. "gb". Countries not listed have no backup feeds.
    static let byCountry: [String: [RSSFeed]] = [
        "gb": [
            feed("BBC News", "https://feeds.bbci.co.uk/news/uk/rss.xml", .home),
            feed("BBC News", "https://feeds.bbci.co.uk/news/politics/rss.xml", .home),
            feed("BBC News", "https://feeds.bbci.co.uk/news/rss.xml", .searchOnly),
            feed("The Guardian", "https://www.theguardian.com/uk/rss", .mixed),
            feed("Sky News", "https://feeds.skynews.com/feeds/rss/uk.xml", .home),
            feed("Sky News", "https://feeds.skynews.com/feeds/rss/home.xml", .searchOnly),
            feed("The Independent", "https://www.independent.co.uk/news/uk/rss", .mixed),
            feed("Daily Mail", "https://www.dailymail.co.uk/news/index.rss", .searchOnly),
            feed("The Telegraph", "https://www.telegraph.co.uk/rss.xml", .mixed),
        ],
        "de": [
            feed("Tagesschau", "https://www.tagesschau.de/xml/rss2/", .mixed),
            feed("Der Spiegel", "https://www.spiegel.de/schlagzeilen/index.rss", .mixed),
            feed("Die Zeit", "https://newsfeed.zeit.de/index", .mixed),
            feed("FAZ", "https://www.faz.net/rss/aktuell/", .mixed),
            feed("Die Welt", "https://www.welt.de/feeds/latest.rss", .mixed),
            feed("Süddeutsche Zeitung", "https://rss.sueddeutsche.de/rss/Topthemen", .mixed),
        ],
        "fr": [
            feed("Le Monde", "https://www.lemonde.fr/rss/une.xml", .mixed),
            feed("Le Figaro", "https://www.lefigaro.fr/rss/figaro_actualites.xml", .mixed),
            feed("France 24", "https://www.france24.com/fr/rss", .mixed),
            feed("Libération", "https://www.liberation.fr/arc/outboundfeeds/rss-all/?outputType=xml", .mixed),
        ],
        "it": [
            feed("ANSA", "https://www.ansa.it/sito/notizie/cronaca/cronaca_rss.xml", .home),
            feed("ANSA", "https://www.ansa.it/sito/notizie/politica/politica_rss.xml", .home),
            feed("ANSA", "https://www.ansa.it/sito/notizie/topnews/topnews_rss.xml", .searchOnly),
            feed("Corriere della Sera", "https://xml2.corriereobjects.it/rss/homepage.xml", .mixed),
            feed("la Repubblica", "https://www.repubblica.it/rss/homepage/rss2.0.xml", .mixed),
        ],
        "es": [
            feed("El País", "https://feeds.elpais.com/mrss-s/pages/ep/site/elpais.com/portada", .mixed),
            feed("El Mundo", "https://e00-elmundo.uecdn.es/elmundo/rss/portada.xml", .mixed),
            feed("20minutos", "https://www.20minutos.es/rss/", .mixed),
        ],
        "nl": [
            feed("NOS", "https://feeds.nos.nl/nosnieuwsbinnenland", .home),
            feed("NOS", "https://feeds.nos.nl/nosnieuwspolitiek", .home),
            feed("NOS", "https://feeds.nos.nl/nosnieuwsalgemeen", .searchOnly),
            feed("NU.nl", "https://www.nu.nl/rss/Algemeen", .mixed),
        ],
        "ie": [
            feed("RTÉ", "https://www.rte.ie/feeds/rss/?index=/news/", .mixed),
        ],
        "at": [
            feed("ORF", "https://rss.orf.at/oesterreich.xml", .home),
            feed("ORF", "https://rss.orf.at/news.xml", .searchOnly),
            feed("Der Standard", "https://www.derstandard.at/rss/inland", .home),
            feed("Der Standard", "https://www.derstandard.at/rss", .searchOnly),
        ],
        "ch": [
            feed("SRF", "https://www.srf.ch/news/bnf/rss/1646", .mixed),
            feed("NZZ", "https://www.nzz.ch/schweiz.rss", .home),
            feed("NZZ", "https://www.nzz.ch/recent.rss", .searchOnly),
        ],
        "se": [
            feed("SVT", "https://www.svt.se/nyheter/rss.xml", .mixed),
            feed("Dagens Nyheter", "https://www.dn.se/rss/", .mixed),
        ],
        "pl": [
            feed("TVN24", "https://tvn24.pl/najnowsze.xml", .mixed),
            feed("RMF24", "https://www.rmf24.pl/feed", .mixed),
        ],
    ]

    /// Words that outlets use for their world-news section, in links (e.g. "/world/",
    /// "/ausland/") or categories (e.g. "International", "Esteri"). Compared as whole words.
    static let worldSectionWords: Set<String> = [
        // English
        "world", "world-news", "worldnews", "international", "global", "us-news", "us-content",
        "europe", "africa", "asia", "americas", "middle-east", "australia-news",
        // German
        "ausland",
        // French
        "monde", "internationale", "afrique", "ameriques", "asie-pacifique", "moyen-orient",
        // Italian
        "esteri", "mondo",
        // Spanish
        "internacional",
        // Dutch
        "buitenland",
        // Swedish
        "utrikes", "varlden",
        // Polish
        "swiat",
    ]

    /// Makes a feed from a name, a web address written as text, and its kind.
    private static func feed(_ outlet: String, _ address: String, _ kind: RSSFeed.Kind) -> RSSFeed {
        // These addresses are written by hand above, so they're always valid.
        RSSFeed(outlet: outlet, url: URL(string: address) ?? URL(filePath: "/"), kind: kind)
    }
}
