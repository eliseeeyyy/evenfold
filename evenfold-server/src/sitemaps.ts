// Google News sitemaps: lists that news websites keep for search engines, updated within a minute or
// two of an article going live, often well before their RSS feeds. The server reads them as an extra,
// faster source of headlines (headline, link and publish time only), every 2 minutes.
//
// Only outlets whose robots.txt lists the sitemap and allows reading it, and whose terms don't forbid
// automated reading, are here. Checked on 8 December 2026. Left out because their robots.txt or terms
// forbid automated, commercial or AI use: BBC News, The Guardian, Daily Mail, i News, The Sun,
// The Mirror, Daily Express, Irish Mirror, Irish Independent and Irish Examiner. Sky News, Morning Star,
// PoliticsHome, the FT, RTÉ and TheJournal.ie have no news sitemap; Channel 4's has no headlines.
//
// Each outlet's lean and kind come from its RSS feed in RSSFeeds.json (the outlet names must match).
// A sitemap lists every section of the website (sport, shopping, showbiz…), so for outlets whose feeds
// cover only some sections, `sections` keeps the same ones (e.g. only "/news/uk/" for The Independent).

export interface Sitemap {
  outlet: string;
  /** Two-letter country code. */
  country: string;
  url: string;
  /** The link paths kept (the sections the outlet's RSS feeds cover). Missing means every section. */
  sections?: string[];
}

// Used only where the sitemap was clearly faster than the outlet's RSS feeds (measured on 8 December
// 2026, both checked every 2 minutes): The Independent (2.7 vs 8.7 minutes after publishing) and the
// Evening Standard (2.3 vs 23.7 minutes). Also allowed, but not clearly faster, so not used: GB News,
// HuffPost UK (slower), The Irish Times and Gript (about the same), The Telegraph and New Statesman
// (no new articles to compare). They can be added here (with `sections`) if that changes:
//   GB News          https://www.gbnews.com/feeds/sitemaps/news_1.xml                      sections /news/, /politics/
//   HuffPost UK      https://www.huffingtonpost.co.uk/static-assets/isolated/huffpostsitemapgeneratorjob-prod-public/uk/sitemaps/sitemap-google-news.xml
//   The Telegraph    https://www.telegraph.co.uk/custom/daily-news/sitemap.xml
//   New Statesman    https://www.newstatesman.com/news-sitemap.xml
//   The Irish Times  https://www.irishtimes.com/arc/outboundfeeds/sitemap-news/?outputType=xml   sections /ireland/, /crime-law/
//   Gript            https://gript.ie/news-sitemap.xml
export const sitemaps: Sitemap[] = [
  { outlet: "The Independent", country: "gb", url: "https://www.independent.co.uk/sitemaps/googlenews", sections: ["/news/uk/"] },
  { outlet: "Evening Standard", country: "gb", url: "https://www.standard.co.uk/sitemaps/googlenews", sections: ["/news/politics/", "/news/uk/"] },
];
