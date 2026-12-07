// The feeds the server reads: the same file the iOS app uses.
//
// There is only ONE copy of the feed list: Evenfold/Resources/RSSFeeds.json in the app.
// When the server is built (`npm run dev` or `npm run deploy`), Wrangler reads that file and
// packs it into the server. So to change the feeds, edit the app's RSSFeeds.json, then
// deploy the server again. Nothing to copy, and the two can never get out of step.
import feedFile from "../../Evenfold/Resources/RSSFeeds.json";

export type Lean = "left" | "centreLeft" | "centre" | "centreRight" | "right" | "unknown";
export type Kind = "home" | "mixed" | "searchOnly";

export interface Feed {
  outlet: string;
  url: string;
  kind: Kind;
  lean: Lean;
  /** Two-letter country code, or "europe" for Europe-wide outlets. */
  country: string;
  /** The feed's language, e.g. "en" or "de". */
  language: string;
}

/** One line of the file. `enabled: false` feeds are listed but not used yet (like in the app). */
interface FileFeed {
  outlet: string;
  url: string;
  kind: Kind;
  lean?: string;
  /** Two-letter language code, e.g. "en" or "de". Missing means "en". */
  language?: string;
  /** Missing means true. */
  enabled?: boolean;
}

interface FeedFile {
  countries: Record<string, FileFeed[]>;
  europeWide: FileFeed[];
}

const leans: Lean[] = ["left", "centreLeft", "centre", "centreRight", "right"];

/** A missing or misspelled lean counts as "unknown", like in the app. */
function checkedLean(value: string | undefined): Lean {
  return leans.includes(value as Lean) ? (value as Lean) : "unknown";
}

/** Every feed, with its country. */
export const feeds: Feed[] = (() => {
  const file = feedFile as FeedFile;
  const list: Feed[] = [];
  for (const [country, countryFeeds] of Object.entries(file.countries)) {
    for (const feed of countryFeeds) {
      if (feed.enabled === false) continue;
      list.push({ outlet: feed.outlet, url: feed.url, kind: feed.kind, lean: checkedLean(feed.lean), country, language: feed.language ?? "en" });
    }
  }
  for (const feed of file.europeWide) {
    if (feed.enabled === false) continue;
    list.push({ outlet: feed.outlet, url: feed.url, kind: feed.kind, lean: checkedLean(feed.lean), country: "europe", language: feed.language ?? "en" });
  }
  return list;
})();

/** The country codes the server has stories for (plus "europe"). */
export const countryCodes = new Set(feeds.map((feed) => feed.country));
