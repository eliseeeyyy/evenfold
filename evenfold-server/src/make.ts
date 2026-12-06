// Making Folds after each news collection, and picking the Daily Fold.
//
// For each country:
// 1. Group the last 24 hours of its stories (world-news stories left out) by shared key words
//    and meaning, see group.ts. New headlines get their embedding from Workers AI first (embed.ts).
// 2. Take the top groups with at least 2 outlets (most outlets, then newest):
//    15 for the UK, 8 for Ireland, 5 for every other country.
// 3. Skip groups already folded whose outlets haven't changed. A group is "already folded"
//    if it shares a story with a saved Fold. Except:
//    - a group that failed gets one more try 2 hours later, even without new outlets
//      (the story may be clearer by then), and
//    - a Fold made with older instructions (`promptVersion`) is remade once.
// 4. Fold the rest with Claude (at most 40 per run, a few at a time), and save them.
// Folds not updated for 7 days are deleted.
import Anthropic from "@anthropic-ai/sdk";
import { DailyCapReached, describe, makeClient, model } from "./claude";
import { addEmbeddings } from "./embed";
import { countryCodes } from "./feeds";
import { makeFold, promptVersion } from "./fold";
import { groupStories, topGroups, type GroupStory, type StoryGroup } from "./group";
import { ukDate, ukHour } from "./time";

const hour = 60 * 60 * 1000;
/** The most story groups folded per country: the UK and Ireland have the most outlets. */
function groupsPerCountry(country: string): number {
  if (country === "gb") return 15;
  if (country === "ie") return 8;
  return 5;
}
/** The most Folds made in one run, so one run never takes too long (the rest wait for the next run). */
const foldsPerRun = 40;
/** How many Folds are made at the same time. */
const foldsAtOnce = 4;
/** How long after failing a group gets its one extra try. */
const retryAfter = 2 * hour;
/** Folds not updated for this long are deleted. */
const keepFoldsFor = 7 * 24 * hour;

export interface FoldEnv {
  DB: D1Database;
  ANTHROPIC_API_KEY?: string;
  /** Workers AI (see wrangler.jsonc), for headline embeddings. */
  AI?: Ai;
  /** Optional, for testing: only fold these countries, e.g. "gb" or "gb,ie". Empty means all. */
  FOLD_COUNTRIES?: string;
}

/** What happened in one run of `makeFolds`. */
export interface FoldReport {
  countries: number;
  groupsChecked: number;
  unchanged: number;
  waiting: number;
  made: number;
  remade: number;
  failed: Array<{ country: string; headline: string; reason: string }>;
  /** The extra tries 2 hours after failing, and how they went. */
  retries: Array<{ country: string; headline: string; result: string }>;
  capReached: boolean;
  deleted: number;
}

/** The countries to fold: every country with feeds (not "europe"), or only the ones in FOLD_COUNTRIES. */
export function foldCountries(env: FoldEnv): string[] {
  const chosen = (env.FOLD_COUNTRIES ?? "").split(",").map((code) => code.trim().toLowerCase()).filter(Boolean);
  return [...countryCodes].filter((code) => code !== "europe" && (chosen.length === 0 || chosen.includes(code))).sort();
}

/** A saved Fold, as needed to recognise its group again. */
interface SavedGroup {
  id: string;
  status: string;
  storyIDs: string[];
  outlets: string[];
  /** When the last attempt failed, or `null` if it worked. */
  failedAt: number | null;
  /** True once a failed group has had its extra try. */
  retried: boolean;
  promptVersion: number;
}

/** A group that needs folding, and the saved Fold it updates (if any). */
interface Job {
  country: string;
  group: StoryGroup;
  saved: SavedGroup | null;
  rank: number;
  /** Why it's being folded, for the logs. */
  why: "new" | "new outlets" | "retry after 2 hours" | "new instructions";
}

/** The saved Fold that shares the most stories with this group, or `null`. */
function savedMatch(group: StoryGroup, saved: SavedGroup[]): SavedGroup | null {
  let best: SavedGroup | null = null;
  let bestShared = 0;
  for (const candidate of saved) {
    const ids = new Set(candidate.storyIDs);
    const shared = group.stories.filter((story) => ids.has(story.id)).length;
    if (shared > bestShared) {
      best = candidate;
      bestShared = shared;
    }
  }
  return best;
}

/** One article per outlet (its newest), as saved with the Fold and shown in the app's Sources. Only `outlets`, if given. */
function sourcesOf(group: StoryGroup, outlets?: string[]) {
  const seen = new Set<string>();
  return group.stories
    .filter((story) => !outlets || outlets.includes(story.outlet))
    .filter((story) => !seen.has(story.outlet) && seen.add(story.outlet))
    .map((story) => ({
      outlet: story.outlet,
      lean: story.lean,
      title: story.title,
      link: story.link,
      publishedAt: new Date(story.publishedAt).toISOString(),
    }));
}

/** The groups in one country that need a (new) Fold. */
async function jobsFor(env: FoldEnv, country: string, now: number): Promise<{ jobs: Job[]; checked: number }> {
  const db = env.DB;
  const { results: rows } = await db
    .prepare(
      `SELECT id, outlet, lean, kind, title, description, link, published_at, embedding
       FROM stories WHERE country = ? AND is_world = 0 AND published_at >= ?`,
    )
    .bind(country, now - 24 * hour)
    .all<Record<string, string | number | null>>();
  const stories: GroupStory[] = rows.map((row) => ({
    id: row.id as string,
    outlet: row.outlet as string,
    lean: row.lean as string,
    kind: row.kind as string,
    title: row.title as string,
    description: row.description as string | null,
    link: row.link as string,
    publishedAt: row.published_at as number,
    embedding: row.embedding ? (JSON.parse(row.embedding as string) as number[]) : null,
  }));
  await addEmbeddings(env.AI, db, stories);
  const groups = topGroups(groupStories(stories), groupsPerCountry(country));

  const { results: savedRows } = await db
    .prepare("SELECT id, status, story_ids, outlets, failed_at, retried, prompt_version FROM folds WHERE country = ?")
    .bind(country)
    .all<{ id: string; status: string; story_ids: string; outlets: string; failed_at: number | null; retried: number; prompt_version: number }>();
  const saved: SavedGroup[] = savedRows.map((row) => ({
    id: row.id,
    status: row.status,
    storyIDs: JSON.parse(row.story_ids),
    outlets: JSON.parse(row.outlets),
    failedAt: row.failed_at,
    retried: row.retried === 1,
    promptVersion: row.prompt_version,
  }));

  const jobs: Job[] = [];
  groups.forEach((group, rank) => {
    const match = savedMatch(group, saved);
    if (!match) {
      jobs.push({ country, group, saved: null, rank, why: "new" });
    } else if (!group.outlets.every((outlet) => match.outlets.includes(outlet))) {
      jobs.push({ country, group, saved: match, rank, why: "new outlets" });
    } else if (match.failedAt !== null && !match.retried && now - match.failedAt >= retryAfter) {
      // Failed, no new outlets, but it's been 2 hours: one more try.
      jobs.push({ country, group, saved: match, rank, why: "retry after 2 hours" });
    } else if (match.status === "ok" && match.promptVersion < promptVersion) {
      jobs.push({ country, group, saved: match, rank, why: "new instructions" });
    }
    // Otherwise it's already folded (or already failed and retried) and unchanged: nothing to do.
  });
  return { jobs, checked: groups.length };
}

/** Adds to today's Fold counts. */
async function countFold(db: D1Database, column: "folds_made" | "folds_failed"): Promise<void> {
  await db
    .prepare(`INSERT INTO claude_usage (day, ${column}) VALUES (?, 1) ON CONFLICT (day) DO UPDATE SET ${column} = ${column} + 1`)
    .bind(ukDate())
    .run();
}

/** Folds one group and saves the result (a new Fold, a remade Fold, or a failure to remember). */
async function runJob(env: FoldEnv & { ANTHROPIC_API_KEY: string }, client: ReturnType<typeof makeClient>, job: Job, report: FoldReport) {
  const { country, group, saved } = job;
  const result = await makeFold(client, env.DB, country, group);
  const isRetry = job.why === "retry after 2 hours";
  const headline = group.stories[0].title;
  const now = Date.now();
  // The whole group is remembered (to recognise it next time), but only the outlets the Fold used are shown.
  const storyIDs = JSON.stringify(group.stories.map((story) => story.id));
  const outlets = JSON.stringify(group.outlets);
  const sources = JSON.stringify(sourcesOf(group, result.ok ? result.outlets : undefined));

  if (result.ok) {
    // A new Fold, or the saved one remade with its new outlets (same ID, so links to it keep working).
    await env.DB
      .prepare(
        `INSERT INTO folds (id, country, status, fail_reason, fold_json, story_ids, outlets, sources, outlet_count,
                            latest_story_at, model, input_tokens, output_tokens, created_at, updated_at,
                            failed_at, retried, prompt_version)
         VALUES (?, ?, 'ok', NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, 0, ?)
         ON CONFLICT (id) DO UPDATE SET status = 'ok', fail_reason = NULL, fold_json = excluded.fold_json,
           story_ids = excluded.story_ids, outlets = excluded.outlets, sources = excluded.sources,
           outlet_count = excluded.outlet_count, latest_story_at = excluded.latest_story_at, model = excluded.model,
           input_tokens = folds.input_tokens + excluded.input_tokens, output_tokens = folds.output_tokens + excluded.output_tokens,
           updated_at = excluded.updated_at, failed_at = NULL, retried = 0, prompt_version = excluded.prompt_version`,
      )
      .bind(
        saved?.id ?? crypto.randomUUID(), country, JSON.stringify(result.fold), storyIDs, outlets, sources,
        result.outlets.length, group.latestAt, model, result.inputTokens, result.outputTokens, now, now, promptVersion,
      )
      .run();
    await countFold(env.DB, "folds_made");
    if (saved) report.remade++;
    else report.made++;
    console.log(`[Folds] ${saved ? "remade" : "made"} ${country} "${result.fold.neutralHeadline}" (${result.outlets.length} outlets, ${job.why})`);
    if (isRetry) {
      report.retries.push({ country, headline, result: "made" });
      console.log(`[Folds] retry after 2 hours worked: ${country} "${headline}"`);
    }
    return;
  }

  // Failed twice. Remember the group (with its outlets) and when it failed: it gets one more try
  // in 2 hours, or sooner if it gains outlets. If it updates a Fold that's already shown, that Fold stays.
  report.failed.push({ country, headline, reason: result.reason });
  await countFold(env.DB, "folds_failed");
  console.warn(`[Folds] skipped ${country} "${headline}" (${job.why}): ${result.reason}`);
  if (isRetry) {
    report.retries.push({ country, headline, result: `failed again: ${result.reason}` });
    console.warn(`[Folds] retry after 2 hours failed again, giving up until new outlets join: ${country} "${headline}"`);
  }
  if (saved) {
    // `prompt_version` is updated too, so a failed remake with new instructions isn't tried every run.
    await env.DB
      .prepare(
        `UPDATE folds SET story_ids = ?, outlets = ?, updated_at = ?, failed_at = ?, retried = ?, prompt_version = ?,
           fail_reason = CASE WHEN status = 'failed' THEN ? ELSE fail_reason END WHERE id = ?`,
      )
      .bind(storyIDs, outlets, now, now, isRetry ? 1 : 0, promptVersion, result.reason, saved.id)
      .run();
  } else {
    await env.DB
      .prepare(
        `INSERT INTO folds (id, country, status, fail_reason, fold_json, story_ids, outlets, sources, outlet_count,
                            latest_story_at, model, input_tokens, output_tokens, created_at, updated_at,
                            failed_at, retried, prompt_version)
         VALUES (?, ?, 'failed', ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)`,
      )
      .bind(
        crypto.randomUUID(), country, result.reason, storyIDs, outlets, sources, group.outlets.length, group.latestAt,
        model, result.inputTokens, result.outputTokens, now, now, now, promptVersion,
      )
      .run();
  }
}

/** Makes the Folds that are new or changed since the last run. */
export async function makeFolds(env: FoldEnv): Promise<FoldReport> {
  const now = Date.now();
  const countries = foldCountries(env);
  const report: FoldReport = {
    countries: countries.length, groupsChecked: 0, unchanged: 0, waiting: 0, made: 0, remade: 0,
    failed: [], retries: [], capReached: false, deleted: 0,
  };

  // Folds not updated for 7 days are deleted (and Daily Fold picks older than 7 days).
  const deleted = await env.DB.prepare("DELETE FROM folds WHERE updated_at < ?").bind(now - keepFoldsFor).run();
  report.deleted = deleted.meta.changes ?? 0;
  await env.DB.prepare("DELETE FROM daily_folds WHERE day < ?").bind(ukDate(new Date(now - keepFoldsFor))).run();

  if (!env.ANTHROPIC_API_KEY) {
    console.error("[Folds] ANTHROPIC_API_KEY isn't set, so no Folds are made. See the README for how to add it.");
    return report;
  }

  // Every country's jobs, taken in turns (each country's top story first, then each one's second…),
  // so if the run or the day's cap ends early, every country has its biggest stories folded.
  const all: Job[] = [];
  for (const country of countries) {
    const { jobs, checked } = await jobsFor(env, country, now);
    report.groupsChecked += checked;
    report.unchanged += checked - jobs.length;
    all.push(...jobs);
  }
  all.sort((a, b) => a.rank - b.rank || b.group.outlets.length - a.group.outlets.length);
  const queue = all.slice(0, foldsPerRun);
  report.waiting = all.length - queue.length;

  // A few at a time. When the day's cap is reached, the rest stop until midnight (UK time).
  const client = makeClient(env.ANTHROPIC_API_KEY);
  const withKey = { ...env, ANTHROPIC_API_KEY: env.ANTHROPIC_API_KEY };
  let keyRejected = false;
  async function worker() {
    for (let job = queue.shift(); job && !report.capReached; job = queue.shift()) {
      try {
        await runJob(withKey, client, job, report);
      } catch (error) {
        if (error instanceof DailyCapReached) {
          if (!report.capReached) console.warn(`[Folds] ${error.message}: no more Folds until midnight (UK time)`);
          report.capReached = true;
        } else if (error instanceof Anthropic.AuthenticationError) {
          // The key is wrong: every other request would fail the same way, so stop this run.
          if (!keyRejected) console.error("[Folds] Claude rejected the API key (401). Check the ANTHROPIC_API_KEY secret. Stopping this run.");
          keyRejected = true;
          queue.length = 0;
        } else {
          // E.g. Claude still busy after the retry: leave it for the next run.
          console.error(`[Folds] couldn't fold ${job.country} "${job.group.stories[0].title}": ${describe(error)}`);
        }
      }
    }
  }
  await Promise.all(Array.from({ length: foldsAtOnce }, worker));

  console.log(
    `[Folds] ${report.made} made, ${report.remade} remade, ${report.failed.length} skipped, ` +
      `${report.unchanged} unchanged, ${report.retries.length} retried after 2 hours, ${report.waiting} waiting for the next run` +
      (report.capReached ? " (daily cap reached)" : ""),
  );
  return report;
}

// MARK: - Daily Fold

/** left + centreLeft, centre, centreRight + right: the three groups a Daily Fold should cover. */
function leanGroup(lean: string): string | null {
  if (lean === "left" || lean === "centreLeft") return "left";
  if (lean === "centre") return "centre";
  if (lean === "right" || lean === "centreRight") return "right";
  return null;
}

/**
 * From 06:00 UK time, picks each country's Daily Fold once a day: from its Folds of the last
 * 24 hours, home news first, then the one covering left, centre and right (if any does),
 * then the most outlets, then the newest. Returns the countries that got a new pick.
 */
export async function pickDailyFolds(env: FoldEnv, now = new Date()): Promise<Record<string, string>> {
  if (ukHour(now) < 6) return {};
  const today = ukDate(now);
  const picked: Record<string, string> = {};
  for (const country of foldCountries(env)) {
    const already = await env.DB.prepare("SELECT 1 FROM daily_folds WHERE country = ? AND day = ?").bind(country, today).first();
    if (already) continue;
    const { results } = await env.DB
      .prepare(
        `SELECT id, fold_json, sources, outlet_count, latest_story_at FROM folds
         WHERE country = ? AND status = 'ok' AND latest_story_at >= ?`,
      )
      .bind(country, now.getTime() - 24 * hour)
      .all<{ id: string; fold_json: string; sources: string; outlet_count: number; latest_story_at: number }>();
    if (results.length === 0) continue;

    const scored = results.map((row) => {
      const leans = new Set((JSON.parse(row.sources) as Array<{ lean: string }>).map((source) => leanGroup(source.lean)));
      return {
        id: row.id,
        isHome: !(JSON.parse(row.fold_json) as { isInternational: boolean }).isInternational,
        coversAll: leans.has("left") && leans.has("centre") && leans.has("right"),
        outlets: row.outlet_count,
        latest: row.latest_story_at,
      };
    });
    scored.sort(
      (a, b) =>
        Number(b.isHome) - Number(a.isHome) || Number(b.coversAll) - Number(a.coversAll) || b.outlets - a.outlets || b.latest - a.latest,
    );
    await env.DB
      .prepare("INSERT OR IGNORE INTO daily_folds (country, day, fold_id, picked_at) VALUES (?, ?, ?, ?)")
      .bind(country, today, scored[0].id, now.getTime())
      .run();
    picked[country] = scored[0].id;
  }
  if (Object.keys(picked).length > 0) console.log(`[Daily] picked ${JSON.stringify(picked)} for ${today}`);
  return picked;
}
