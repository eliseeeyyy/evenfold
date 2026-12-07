// The news collection that runs every 15 minutes.
//
// 1. Download every feed at the same time (each one gets at most 5 seconds; slow or broken ones are skipped).
// 2. Read and clean the stories with the app's rules (see clean.ts).
// 3. Save new stories in the D1 database; stories already saved are left as they are.
// 4. Delete stories older than 72 hours.
// 5. Write down how the run went, for /v1/health.
import { cleaned, decoded, isNewsStory, isSport, isWorldSection, tags, titleKey } from "./clean";
import { feeds, type Feed } from "./feeds";
import { readFeed } from "./parse";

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

/** A short fingerprint of a story's link (or ID), so the same story always gets the same ID. */
async function storyID(country: string, key: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${country}|${key}`));
  return [...new Uint8Array(bytes).slice(0, 12)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Downloads and cleans one feed. Throws (with a short reason) if it fails. */
async function storiesFrom(feed: Feed, now: number): Promise<Story[]> {
  const response = await fetch(feed.url, {
    signal: AbortSignal.timeout(feedTimeout),
    headers: { "User-Agent": "Evenfold/1.0 (news reader; +https://github.com/eliseeeyyy)", Accept: "application/rss+xml, application/xml, text/xml, */*" },
  });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  const items = readFeed(await response.text());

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
    });
  }
  // The newest few only.
  return stories.sort((a, b) => b.publishedAt - a.publishedAt).slice(0, storiesPerFeed);
}

/** What happened in one run (also returned when the job is started by hand). */
export interface RunReport {
  startedAt: number;
  finishedAt: number;
  feedsTotal: number;
  feedsFailed: Array<{ country: string; outlet: string; url: string; reason: string }>;
  storiesFound: number;
  storiesNew: number;
  storiesDeleted: number;
}

/** Runs one collection: download, clean, save, tidy up, and record it. */
export async function collect(db: D1Database): Promise<RunReport> {
  const startedAt = Date.now();

  // 1–2. Every feed at the same time. One feed failing never stops the others.
  const results = await Promise.allSettled(feeds.map((feed) => storiesFrom(feed, startedAt)));
  const feedsFailed: RunReport["feedsFailed"] = [];
  const all: Story[] = [];
  results.forEach((result, index) => {
    const feed = feeds[index];
    if (result.status === "fulfilled") {
      all.push(...result.value);
    } else {
      const error = result.reason as Error;
      const reason = error?.name === "TimeoutError" ? "took longer than 5 seconds" : String(error?.message ?? error);
      feedsFailed.push({ country: feed.country, outlet: feed.outlet, url: feed.url, reason });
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

  // 3. Save. "INSERT OR IGNORE" skips stories that are already saved (same ID or same headline),
  // so each story keeps the time it was first collected. Sent in groups to keep requests small.
  const insert = db.prepare(
    `INSERT OR IGNORE INTO stories
       (id, country, outlet, lean, kind, language, title, description, link, image_url, category, is_world, title_key, published_at, collected_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  );
  let storiesNew = 0;
  for (let start = 0; start < unique.length; start += 100) {
    const group = unique.slice(start, start + 100).map((story) =>
      insert.bind(
        story.id, story.country, story.outlet, story.lean, story.kind, story.language, story.title, story.description,
        story.link, story.imageURL, story.category, story.isWorld ? 1 : 0, story.titleKey, story.publishedAt, startedAt,
      ),
    );
    const saved = await db.batch(group);
    storiesNew += saved.reduce((total, result) => total + (result.meta.changes ?? 0), 0);
  }

  // 4. Delete stories older than 72 hours.
  const deleted = await db.prepare("DELETE FROM stories WHERE published_at < ?").bind(startedAt - deleteOlderThan).run();
  // Keep the run history short too (about a week of runs).
  await db.prepare("DELETE FROM runs WHERE id NOT IN (SELECT id FROM runs ORDER BY id DESC LIMIT 700)").run();

  // 5. Record the run.
  const report: RunReport = {
    startedAt,
    finishedAt: Date.now(),
    feedsTotal: feeds.length,
    feedsFailed,
    storiesFound: unique.length,
    storiesNew,
    storiesDeleted: deleted.meta.changes ?? 0,
  };
  await db
    .prepare(
      `INSERT INTO runs (started_at, finished_at, feeds_total, feeds_failed, stories_found, stories_new, failed_feeds)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(report.startedAt, report.finishedAt, report.feedsTotal, feedsFailed.length, report.storiesFound, storiesNew, JSON.stringify(feedsFailed))
    .run();

  console.log(
    `[Collect] ${report.feedsTotal - feedsFailed.length}/${report.feedsTotal} feeds, ${report.storiesFound} stories, ` +
      `${storiesNew} new, ${report.storiesDeleted} deleted, ${report.finishedAt - startedAt} ms`,
  );
  return report;
}
