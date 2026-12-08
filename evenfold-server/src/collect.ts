// The news collection that runs every 2 minutes.
//
// Every 2 minutes, the fast sources: Google News sitemaps (see sitemaps.ts) and the RSS feeds of UK and
// Irish outlets without one, so new headlines in the countries that get Folds arrive within minutes.
// Every 10 minutes, everything: also every other country's feeds, and the RSS feeds of outlets with a
// sitemap (they add each article's summary and photo, which sitemaps don't have).
//
// 1. Download those sources at the same time (each gets at most 5 seconds; slow or broken ones are skipped).
//    Politely: each feed is asked "anything new since last time?" (its ETag / Last-Modified), so an
//    unchanged feed answers "304 Not Modified" with nothing to download or read. A feed that answers
//    429 (too many requests) or 403 (forbidden) is left alone for 30 minutes.
// 2. Read and clean the stories with the app's rules (see clean.ts).
// 3. Save new stories in the D1 database; stories already saved are left as they are. Each source
//    remembers its links from last time, so only new articles are read in full and saved.
// 4. Delete stories older than 72 hours.
// 5. Write down how the run went, for /v1/health.
import { cleaned, decoded, isNewsStory, isSport, isWorldSection, tags, titleKey } from "./clean";
import { feeds, type Feed } from "./feeds";
import { readFeed, readSitemap, type FeedItem } from "./parse";
import { sitemaps } from "./sitemaps";

/** A cleaned story, ready to save. */
export interface Story {
  id: string;
  country: string;
  outlet: string;
  lean: string;
  kind: string;
  /** The feed's language, e.g. "en" or "de". */
  language: string;
  title: string;
  description: string | null;
  link: string;
  imageURL: string | null;
  category: string | null;
  isWorld: boolean;
  titleKey: string;
  publishedAt: number;
  /** True if it came from an RSS feed, false from a sitemap. */
  fromFeed: boolean;
}

const hour = 60 * 60 * 1000;
/** Stories older than this aren't saved (some feeds keep very old stories at the top). */
const keepNewerThan = 48 * hour;
/** Stories older than this are deleted from the database. */
const deleteOlderThan = 72 * hour;
/** The most stories kept from one feed (its newest ones), the same as the app. */
const storiesPerFeed = 40;
/** Each feed gets at most this long to download. */
const feedTimeout = 5_000;
/** A feed that answers 429 or 403 isn't asked again for this long. */
const pauseAfterRefusal = 30 * 60 * 1000;

/** What we remember about a feed between runs (the feed_state table). */
interface FeedState {
  etag: string | null;
  lastModified: string | null;
  pausedUntil: number | null;
  /** Fingerprints of its links last time (`null` before the first time): those were saved already. */
  lastLinks: string[] | null;
}

/** A link's path, e.g. "/news/uk/some-story.html" (empty if it isn't a link). */
function pathOf(link: string): string {
  try {
    return new URL(link).pathname;
  } catch {
    return "";
  }
}

/** A short fingerprint of a link (FNV-1a), to remember a source's links cheaply. */
function fingerprint(link: string): string {
  let hash = 0x811c9dc5;
  for (let index = 0; index < link.length; index++) {
    hash ^= link.charCodeAt(index);
    hash = Math.imul(hash, 0x01000193);
  }
  return (hash >>> 0).toString(36);
}

/** One feed's result: its new stories, "unchanged" (304), or "paused" (asked us to slow down earlier). */
type FeedResult =
  | { kind: "changed"; stories: Story[]; state: FeedState }
  | { kind: "unchanged" }
  | { kind: "paused" };

/** A place headlines come from: an RSS feed, or an outlet's news sitemap (with its feed's details). */
interface Source {
  /** The feed, or for a sitemap its outlet's first feed (for the outlet's name, lean, kind and language). */
  feed: Feed;
  url: string;
  isSitemap: boolean;
  /** For a sitemap: the link paths kept (see sitemaps.ts). */
  sections?: string[];
}

/** Outlets with a news sitemap, as "country|outlet". */
const sitemapOutlets = new Set(sitemaps.map((sitemap) => `${sitemap.country}|${sitemap.outlet}`));

/** Every source: the sitemaps (each with its outlet's feed details), then every feed. */
const allSources: Source[] = [
  ...sitemaps.flatMap((sitemap) => {
    const feed = feeds.find((candidate) => candidate.outlet === sitemap.outlet && candidate.country === sitemap.country);
    return feed ? [{ feed, url: sitemap.url, isSitemap: true, sections: sitemap.sections }] : [];
  }),
  ...feeds.map((feed) => ({ feed, url: feed.url, isSitemap: false })),
];

/** The fast sources: sitemaps, and the UK and Irish feeds of outlets without a sitemap. */
const fastSources = allSources.filter((source) =>
  source.isSitemap || (["gb", "ie"].includes(source.feed.country) && !sitemapOutlets.has(`${source.feed.country}|${source.feed.outlet}`)),
);

/**
 * A link written the same way every time (lowercase, no "https://", "www.", "?…", "#…" or slash at the
 * end), to recognise one article from its sitemap and its feed. The same steps as migration 0011.
 */
export function linkKey(link: string): string {
  let key = link.toLowerCase().replaceAll("https://", "").replaceAll("http://", "");
  if (key.startsWith("www.")) key = key.slice(4);
  key = key.split("?")[0]!.split("#")[0]!;
  return key.replace(/\/+$/, "");
}

/** A short fingerprint of a story's link (or ID), so the same story always gets the same ID. */
async function storyID(country: string, key: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${country}|${key}`));
  return [...new Uint8Array(bytes).slice(0, 12)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** A feed's refusal (429 or 403): remembered, so the feed is paused for 30 minutes. */
class FeedRefused extends Error {}

/**
 * Downloads and cleans one feed or sitemap, if it changed since last time. Throws (with a short reason)
 * if it fails.
 * - Parameter state: what the source told us last time (`null` the first time).
 */
async function storiesFrom(source: Source, now: number, state: FeedState | null): Promise<FeedResult> {
  const feed = source.feed;
  if (state?.pausedUntil && state.pausedUntil > now) return { kind: "paused" };
  const headers: Record<string, string> = {
    "User-Agent": "Evenfold/1.0 (news reader; +https://github.com/eliseeeyyy)",
    Accept: "application/rss+xml, application/xml, text/xml, */*",
  };
  // "Only send it if it changed since this version."
  if (state?.etag) headers["If-None-Match"] = state.etag;
  if (state?.lastModified) headers["If-Modified-Since"] = state.lastModified;
  const response = await fetch(source.url, { signal: AbortSignal.timeout(feedTimeout), headers });
  if (response.status === 304) return { kind: "unchanged" };
  if (response.status === 429 || response.status === 403) throw new FeedRefused(`HTTP ${response.status}: paused for 30 minutes`);
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  const body = await response.text();
  // A sitemap has only headlines, links, dates and sometimes a photo (no summary or categories).
  const allItems: FeedItem[] = source.isSitemap
    ? readSitemap(body)
        // Only the sections the outlet's feeds cover.
        .filter((item) => !source.sections || source.sections.some((section) => pathOf(item.link).startsWith(section)))
        .map((item) => ({ ...item, summary: "", guid: "", categories: [] }))
    : readFeed(body);
  // Only articles that weren't there last time: the others were saved then.
  const links = allItems.map((item) => fingerprint(item.link));
  const seenBefore = new Set(state?.lastLinks ?? []);
  const items = allItems.filter((_, index) => !seenBefore.has(links[index]!));
  const newState: FeedState = {
    etag: response.headers.get("ETag"),
    lastModified: response.headers.get("Last-Modified"),
    pausedUntil: null,
    lastLinks: [...new Set(links)],
  };

  const stories: Story[] = [];
  for (const item of items) {
    const title = cleaned(item.title);
    const link = decoded(item.link).trim();
    // No headline or no proper link: not usable.
    if (!title || !/^https?:\/\//.test(link)) continue;
    const storyTags = tags(link, item.categories);
    if (!isNewsStory(title, storyTags)) continue;

    // A story without a date counts as published now.
    const date = Date.parse(item.dateText);
    const publishedAt = Number.isNaN(date) ? now : Math.min(date, now);
    if (now - publishedAt > keepNewerThan) continue;

    const summary = cleaned(item.summary);
    stories.push({
      id: await storyID(feed.country, item.guid || link),
      country: feed.country,
      outlet: feed.outlet,
      lean: feed.lean,
      kind: feed.kind,
      language: feed.language,
      title,
      // Skip descriptions that are empty or just repeat the headline.
      description: summary && summary !== title ? summary.slice(0, 600) : null,
      link,
      imageURL: item.imageURL ? decoded(item.imageURL) : null,
      category: isSport(storyTags) ? "Sport" : null,
      isWorld: feed.kind !== "home" && isWorldSection(storyTags),
      titleKey: titleKey(title),
      publishedAt,
      fromFeed: !source.isSitemap,
    });
  }
  // The newest few only.
  return { kind: "changed", stories: stories.sort((a, b) => b.publishedAt - a.publishedAt).slice(0, storiesPerFeed), state: newState };
}

/** Every feed's saved state, by URL. */
async function feedStates(db: D1Database): Promise<Map<string, FeedState>> {
  const { results } = await db.prepare("SELECT url, etag, last_modified, paused_until, last_links FROM feed_state").all<{
    url: string; etag: string | null; last_modified: string | null; paused_until: number | null; last_links: string | null;
  }>();
  return new Map(results.map((row) => [row.url, {
    etag: row.etag, lastModified: row.last_modified, pausedUntil: row.paused_until,
    lastLinks: row.last_links ? (JSON.parse(row.last_links) as string[]) : null,
  }]));
}

/** What happened in one run (also returned when the job is started by hand). */
export interface RunReport {
  startedAt: number;
  finishedAt: number;
  feedsTotal: number;
  /** Feeds that had something new (the rest answered "not modified", were paused, or failed). */
  feedsChanged: number;
  /** Feeds left alone for 30 minutes after a 429 or 403. */
  feedsPaused: number;
  feedsFailed: Array<{ country: string; outlet: string; url: string; reason: string }>;
  storiesFound: number;
  storiesNew: number;
  storiesDeleted: number;
}

/**
 * Runs one collection: download, clean, save, tidy up, and record it.
 * - Parameter which: "fast" (every 2 minutes) or "all" (every 10 minutes), see the top of this file.
 */
export async function collect(db: D1Database, which: "fast" | "all" = "all"): Promise<RunReport> {
  const startedAt = Date.now();
  const sources = which === "fast" ? fastSources : allSources;

  // 1–2. Every feed at the same time. One feed failing never stops the others.
  const states = await feedStates(db);
  const results = await Promise.allSettled(sources.map((source) => storiesFrom(source, startedAt, states.get(source.url) ?? null)));
  const feedsFailed: RunReport["feedsFailed"] = [];
  const all: Story[] = [];
  let feedsChanged = 0;
  let feedsPaused = 0;
  // Only feeds whose remembered state changed are written back (most runs: very few).
  const saveState = db.prepare(
    `INSERT INTO feed_state (url, etag, last_modified, paused_until, last_links) VALUES (?, ?, ?, ?, ?)
     ON CONFLICT (url) DO UPDATE SET etag = excluded.etag, last_modified = excluded.last_modified,
       paused_until = excluded.paused_until, last_links = excluded.last_links`,
  );
  const stateUpdates: D1PreparedStatement[] = [];
  results.forEach((result, index) => {
    const { feed, url } = sources[index]!;
    const old = states.get(url);
    if (result.status === "fulfilled") {
      const value = result.value;
      if (value.kind === "paused") feedsPaused++;
      if (value.kind !== "changed") return;
      feedsChanged++;
      all.push(...value.stories);
      const linksChanged = old?.lastLinks?.join() !== value.state.lastLinks?.join();
      if (linksChanged || old?.etag !== value.state.etag || old?.lastModified !== value.state.lastModified || old?.pausedUntil) {
        stateUpdates.push(saveState.bind(url, value.state.etag, value.state.lastModified, null, JSON.stringify(value.state.lastLinks)));
      }
    } else {
      const error = result.reason as Error;
      const reason = error?.name === "TimeoutError" ? "took longer than 5 seconds" : String(error?.message ?? error);
      feedsFailed.push({ country: feed.country, outlet: feed.outlet, url, reason });
      // Asked us to slow down: leave it alone for 30 minutes (and ask for everything again after).
      if (error instanceof FeedRefused) {
        console.warn(`[Collect] ${feed.outlet} (${url}) ${reason}`);
        stateUpdates.push(saveState.bind(url, null, null, startedAt + pauseAfterRefusal, null));
      }
    }
  });

  // Each story once: the same story can be in two feeds of one outlet (same ID),
  // or posted twice with the same headline. Newest first, so the newest copy is kept.
  all.sort((a, b) => b.publishedAt - a.publishedAt);
  const seenIDs = new Set<string>();
  const seenTitles = new Set<string>();
  const unique = all.filter((story) => {
    const titleSeen = `${story.country}|${story.titleKey}`;
    if (seenIDs.has(story.id) || seenTitles.has(titleSeen)) return false;
    seenIDs.add(story.id);
    seenTitles.add(titleSeen);
    return true;
  });

  // 3. Save. Stories already saved are skipped (same ID, same headline, or the same link, e.g. from the
  // outlet's sitemap and then its feed), so each story keeps the time it was first collected.
  // Sent in groups to keep requests small.
  const insert = db.prepare(
    `INSERT OR IGNORE INTO stories
       (id, country, outlet, lean, kind, language, title, description, link, image_url, category, is_world, title_key, published_at, collected_at, link_key)
     SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
     WHERE NOT EXISTS (SELECT 1 FROM stories WHERE country = ? AND link_key = ?)`,
  );
  // A story first saved from a sitemap has no summary and maybe no photo: its feed fills them in.
  const fillIn = db.prepare(
    `UPDATE stories SET description = COALESCE(description, ?), image_url = COALESCE(image_url, ?)
     WHERE country = ? AND link_key = ? AND ((description IS NULL AND ? IS NOT NULL) OR (image_url IS NULL AND ? IS NOT NULL))`,
  );
  let storiesNew = 0;
  for (let start = 0; start < unique.length; start += 50) {
    // Which statements are inserts (the rest are fill-ins), to count the new stories.
    const isInsert: boolean[] = [];
    const group = unique.slice(start, start + 50).flatMap((story) => {
      const key = linkKey(story.link);
      const statements = [
        insert.bind(
          story.id, story.country, story.outlet, story.lean, story.kind, story.language, story.title, story.description,
          story.link, story.imageURL, story.category, story.isWorld ? 1 : 0, story.titleKey, story.publishedAt, startedAt, key,
          story.country, key,
        ),
      ];
      // Only for outlets with a sitemap (the only stories saved without a summary), and only with something to add.
      if (story.fromFeed && sitemapOutlets.has(`${story.country}|${story.outlet}`) && (story.description || story.imageURL)) {
        statements.push(fillIn.bind(story.description, story.imageURL, story.country, key, story.description, story.imageURL));
      }
      isInsert.push(true, ...statements.slice(1).map(() => false));
      return statements;
    });
    const saved = await db.batch(group);
    storiesNew += saved.reduce((total, result, index) => total + (isInsert[index] ? result.meta.changes ?? 0 : 0), 0);
  }

  // Remember what each source had, only now that its new stories are saved (if saving failed, they're
  // tried again next run).
  if (stateUpdates.length > 0) await db.batch(stateUpdates);

  // 4. Delete stories older than 72 hours.
  const deleted = await db.prepare("DELETE FROM stories WHERE published_at < ?").bind(startedAt - deleteOlderThan).run();
  // Keep the run history short too (about two days of runs, one every 2 minutes).
  await db.prepare("DELETE FROM runs WHERE id < (SELECT MIN(id) FROM (SELECT id FROM runs ORDER BY id DESC LIMIT 1500))").run();

  // 5. Record the run.
  const report: RunReport = {
    startedAt,
    finishedAt: Date.now(),
    feedsTotal: sources.length,
    feedsChanged,
    feedsPaused,
    feedsFailed,
    storiesFound: unique.length,
    storiesNew,
    storiesDeleted: deleted.meta.changes ?? 0,
  };
  await db
    .prepare(
      `INSERT INTO runs (started_at, finished_at, feeds_total, feeds_failed, stories_found, stories_new, failed_feeds, feeds_changed, feeds_paused)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(report.startedAt, report.finishedAt, report.feedsTotal, feedsFailed.length, report.storiesFound, storiesNew, JSON.stringify(feedsFailed),
      feedsChanged, feedsPaused)
    .run();

  console.log(
    `[Collect] ${which}: ${feedsChanged} of ${report.feedsTotal} sources changed (${report.feedsTotal - feedsChanged - feedsPaused - feedsFailed.length} unchanged, ` +
      `${feedsPaused} paused, ${feedsFailed.length} failed), ${report.storiesFound} stories, ` +
      `${storiesNew} new, ${report.storiesDeleted} deleted, ${report.finishedAt - startedAt} ms`,
  );
  return report;
}
