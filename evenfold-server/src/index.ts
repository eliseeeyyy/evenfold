// Evenfold's server: a Cloudflare Worker.
//
// It does two things:
// - `scheduled` (the Cron Triggers in wrangler.jsonc):
//   - every 2 minutes it collects news from the fast sources (news sitemaps and UK and Irish feeds),
//     and every 10 minutes from every source (collect.ts), so new headlines reach Today within minutes;
//   - every 5 minutes it makes Folds of the biggest new or changed stories with Claude Haiku (make.ts),
//     prepares "How Europe sees it" for new international Folds, and from 06:00 UK time picks each
//     country's Daily Fold. Never two of these at once (a lock in the job_locks table).
// - `fetch`: it answers the app's requests:
//     GET  /v1/today?country=gb   → everything Today shows, in one answer (see `today` below)
//     GET  /v1/folds?country=gb   → that country's Folds from the last 24 hours, newest first
//     GET  /v1/folds/{id}         → one Fold
//     GET  /v1/folds/{id}/europe  → its "How Europe sees it" view, if it's been made
//     POST /v1/folds/{id}/simple  → makes its "Explain Simply" version if needed (the first request makes
//                                   it and saves it for everyone; later ones return the saved one)
//     POST /v1/folds/{id}/europe  → the same for "How Europe sees it" (international Folds have theirs
//                                   ready already; with "Accept: application/x-ndjson" a new one is
//                                   streamed part by part, see `europeOnDemand`)
//   These two can ask Claude, so they're also limited to 10 a minute per IP address, and count towards
//   the daily Claude cap (503 when it's reached).
//     GET  /v1/stories?country=gb → that country's stories, newest first (at most 100)
//     GET  /v1/health             → the last collection, and today's Folds, Claude requests, tokens and cost
//     POST /v1/admin/run          → collects the news and makes Folds now (needs the admin key, for testing)
//     POST /v1/admin/merge-duplicates → merges Folds already saved twice for the same story (admin key)
//
// Every request needs the header "X-Evenfold-Key" (the APP_KEY secret), or it gets 401.
// Each IP address can make at most 60 requests a minute, or it gets 429.
// Answers are kept for 60 seconds, so many people opening the app at once don't each ask the database.
import { DailyCapReached, capWarningShare, costOf, describe, todaysCap, type Tokens } from "./claude";
import { makeClues } from "./clues";
import { embedNewHeadlines, europeViewIsFresh, makeEuropeViews, type EuropePart } from "./europe";
import { makeSimpleVersions } from "./simple";
import { collect } from "./collect";
import { countryCodes } from "./feeds";
import { groupStories, type GroupStory } from "./group";
import { foldCountries, foldedCountries, makeFolds, pickDailyFolds, type FoldEnv } from "./make";
import { makeClient } from "./claude";
import { mergeExistingDuplicates } from "./merge";
import { ukDate } from "./time";

export interface Env extends FoldEnv {
  /** The D1 database (see wrangler.jsonc). */
  DB: D1Database;
  /** Secret: the value the app sends in "X-Evenfold-Key". */
  APP_KEY?: string;
  /** Secret: the value for "X-Evenfold-Admin-Key", to run the job by hand. */
  ADMIN_KEY?: string;
  /** Cloudflare's rate limiter (see wrangler.jsonc): 60 requests a minute per IP address. */
  RATE_LIMITER?: RateLimit;
  /** A stricter one for requests that can ask Claude: 10 a minute per IP address. */
  CLAUDE_LIMITER?: RateLimit;
}

/** How long an answer can be reused, in seconds. */
const cacheSeconds = 60;
const hour = 60 * 60 * 1000;

/**
 * Answers saved in this Worker's memory for 60 seconds, by address.
 * (Cloudflare's own Cache API doesn't work on workers.dev addresses, so the Worker keeps its own.)
 * On top of that, the Cache-Control header lets the phone reuse answers too.
 */
const recentAnswers = new Map<string, { body: string; savedAt: number }>();

function json(body: string, status = 200): Response {
  return new Response(body, {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      // "private": only the phone keeps a copy, not shared caches (the answers need a key).
      "Cache-Control": status === 200 ? `private, max-age=${cacheSeconds}` : "no-store",
    },
  });
}

function error(message: string, status: number): Response {
  return json(JSON.stringify({ error: message }), status);
}

/** The answer for this address from the last 60 seconds, or a fresh one (which is then saved). */
async function cached(key: string, make: () => Promise<unknown>): Promise<Response> {
  const saved = recentAnswers.get(key);
  if (saved && Date.now() - saved.savedAt < cacheSeconds * 1000) {
    return json(saved.body);
  }
  const result = await make();
  if (result === null) return error("Not found.", 404);
  const body = JSON.stringify(result);
  recentAnswers.set(key, { body, savedAt: Date.now() });
  return json(body);
}

/**
 * True if the header holds the expected secret. Compared in constant time, so the answer's
 * timing doesn't give away how much of a guess was right. A missing secret never matches.
 */
function hasKey(request: Request, header: string, secret: string | undefined): boolean {
  const given = request.headers.get(header);
  if (!secret || !given) return false;
  const encoder = new TextEncoder();
  const a = encoder.encode(given);
  const b = encoder.encode(secret);
  return a.byteLength === b.byteLength && crypto.subtle.timingSafeEqual(a, b);
}

// MARK: - Folds

interface FoldRow {
  id: string;
  simple_json: string | null;
  country: string;
  fold_json: string;
  sources: string;
  outlet_count: number;
  latest_story_at: number;
  model: string;
  created_at: number;
  updated_at: number;
}

/** What's saved alongside the Folds: Guess the Side clues by article link, and Europe views by Fold ID. */
interface Extras {
  clues: Map<string, string>;
  europe: Map<string, number>;
  /** Folds whose view was looked for and none was made (home news, or no coverage abroad). */
  europeChecked: Set<string>;
}

/** The clues and Europe views for a country's Folds (one query each). */
async function extrasFor(db: D1Database, country: string): Promise<Extras> {
  const { results: clues } = await db
    .prepare("SELECT link, clue FROM clues WHERE country = ? AND clue != ''")
    .bind(country)
    .all<{ link: string; clue: string }>();
  const { results: views } = await db
    .prepare(
      `SELECT fold_id, view_json FROM europe_views JOIN folds ON folds.id = europe_views.fold_id
       WHERE folds.country = ?`,
    )
    .bind(country)
    .all<{ fold_id: string; view_json: string | null }>();
  const made = views.filter((row) => row.view_json !== null);
  return {
    clues: new Map(clues.map((row) => [row.link, row.clue])),
    europe: new Map(made.map((row) => [row.fold_id, (JSON.parse(row.view_json!) as { countries: unknown[] }).countries.length])),
    europeChecked: new Set(views.filter((row) => row.view_json === null).map((row) => row.fold_id)),
  };
}

/**
 * A Fold as the app gets it. `imageURL` is a photo from one of its articles, if there is one.
 * - simple: the "Explain Simply" version (null until it's made, or if it couldn't be).
 * - sources[].clue: the "Guess the Side" clue for left-side and right-side outlets' headlines.
 * - europeCountries: how many countries its "How Europe sees it" view covers (0 = no view);
 *   the view itself is at /v1/folds/{id}/europe.
 * - europeChecked: true if the view was looked for and there's none (home news, or no coverage
 *   abroad); false with europeCountries 0 means nobody has opened it yet (POST makes it).
 */
function foldJSON(row: FoldRow, dailyID: string | null, imageURL: string | null = null, extras?: Extras) {
  const fold = JSON.parse(row.fold_json);
  const simple = row.simple_json ? JSON.parse(row.simple_json) : null;
  const side = (content: { label: string; summary: string } | null, outlets: string[]) =>
    content ? { label: content.label, summary: content.summary, outlets } : null;
  return {
    id: row.id,
    country: row.country,
    isDaily: row.id === dailyID,
    neutralHeadline: fold.neutralHeadline,
    inShort: fold.inShort,
    category: fold.category,
    facts: fold.facts,
    sideA: side(fold.sideA, fold.sideAOutlets),
    sideB: side(fold.sideB, fold.sideBOutlets),
    wordsTheyUsed: fold.wordsTheyUsed,
    whyItMatters: fold.whyItMatters,
    hardTerms: fold.hardTerms,
    isInternational: fold.isInternational,
    simple: simple && !simple.skipped ? simple : null,
    sources: (JSON.parse(row.sources) as Array<{ link: string }>).map((source) => ({ ...source, clue: extras?.clues.get(source.link) ?? null })),
    europeCountries: extras?.europe.get(row.id) ?? 0,
    europeChecked: extras?.europeChecked.has(row.id) ?? false,
    outletCount: row.outlet_count,
    latestStoryAt: new Date(row.latest_story_at).toISOString(),
    imageURL,
    model: row.model,
    createdAt: new Date(row.created_at).toISOString(),
    updatedAt: new Date(row.updated_at).toISOString(),
  };
}

/** The country's newest Daily Fold pick (today's, or yesterday's before 06:00). */
async function dailyFoldID(db: D1Database, country: string): Promise<string | null> {
  const row = await db
    .prepare("SELECT fold_id FROM daily_folds WHERE country = ? ORDER BY day DESC LIMIT 1")
    .bind(country)
    .first<{ fold_id: string }>();
  return row?.fold_id ?? null;
}

/** GET /v1/folds?country=gb: the last 24 hours' Folds (and the Daily Fold), newest first. */
async function folds(db: D1Database, country: string) {
  const dailyID = await dailyFoldID(db, country);
  const { results } = await db
    .prepare(
      `SELECT * FROM folds WHERE country = ? AND status = 'ok' AND (latest_story_at >= ? OR id = ?)
       ORDER BY latest_story_at DESC`,
    )
    .bind(country, Date.now() - 24 * hour, dailyID ?? "")
    .all<FoldRow>();
  const extras = await extrasFor(db, country);
  return { country, count: results.length, folds: results.map((row) => foldJSON(row, dailyID, null, extras)) };
}

/** GET /v1/folds/{id}, or `null` if there's no such Fold. */
async function fold(db: D1Database, id: string) {
  const row = await db.prepare("SELECT * FROM folds WHERE id = ? AND status = 'ok'").bind(id).first<FoldRow>();
  if (!row) return null;
  return foldJSON(row, await dailyFoldID(db, row.country), null, await extrasFor(db, row.country));
}

// MARK: - Today

/** How long a story with 2+ outlets counts as "Folding soon": a run (every 5 minutes) should fold it well before. */
const foldingSoonFor = 30 * 60 * 1000;

/** The order for picking a headline to show: never a left-side or right-side outlet's if there's another. */
const leanOrder = ["centre", "unknown", "centreLeft", "centreRight", "left", "right"];

/** A story without a Fold, as a plain headline row. */
function headlineJSON(story: GroupStory, outletCount: number) {
  return {
    outlet: story.outlet,
    lean: story.lean,
    headline: story.title,
    link: story.link,
    publishedAt: new Date(story.publishedAt).toISOString(),
    outletCount,
  };
}

/**
 * GET /v1/today?country=gb: everything Today shows, in one answer.
 * - dailyFold: the country's Daily Fold (also in `folds`).
 * - folds: every Fold from the last 48 hours, newest first, each with its photo.
 * - foldingSoon: stories with 2+ outlets from the last 30 minutes that aren't folded yet
 *   (the next run folds them). Shown with their most centrist outlet's headline.
 * - moreHeadlines: every other story from the last 24 hours that has no Fold: single-outlet stories,
 *   and groups that couldn't be folded (newest first, at most 100).
 * Stories are grouped the same way as for folding (group.ts), so a headline is in exactly one place.
 */
async function today(db: D1Database, country: string) {
  const now = Date.now();
  // Countries without Folds (everyone but the UK and Ireland for now): all their stories are headlines.
  const hasFolds = foldedCountries.includes(country);
  const dailyID = await dailyFoldID(db, country);
  const { results: rows } = await db
    .prepare(
      `SELECT * FROM folds WHERE country = ? AND status = 'ok' AND (latest_story_at >= ? OR id = ?)
       ORDER BY latest_story_at DESC`,
    )
    .bind(hasFolds ? country : "", now - 48 * hour, dailyID ?? "")
    .all<FoldRow & { story_ids: string }>();

  // The last 24 hours of the country's stories (not world news), with their photos and embeddings.
  const { results: storyRows } = await db
    .prepare(
      `SELECT id, outlet, lean, kind, title, description, link, image_url, published_at, embedding
       FROM stories WHERE country = ? AND is_world = 0 AND language = 'en' AND published_at >= ?`,
    )
    .bind(country, now - 24 * hour)
    .all<Record<string, string | number | null>>();
  const photos = new Map(storyRows.filter((row) => row.image_url).map((row) => [row.id as string, row.image_url as string]));

  // Each Fold with a photo from one of its stories, its simple version, clues and Europe view count.
  const extras = await extrasFor(db, country);
  const folded = new Set<string>();
  const folds = rows.map((row) => {
    const ids = JSON.parse(row.story_ids) as string[];
    ids.forEach((id) => folded.add(id));
    const photo = ids.map((id) => photos.get(id)).find(Boolean) ?? null;
    return foldJSON(row, dailyID, photo, extras);
  });

  // Everything else: group the stories, and leave out groups that already have a Fold.
  const stories: GroupStory[] = storyRows.map((row) => ({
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
  const foldingSoon: Array<ReturnType<typeof headlineJSON>> = [];
  const moreHeadlines: Array<ReturnType<typeof headlineJSON>> = [];
  for (const group of groupStories(stories)) {
    if (group.stories.some((story) => folded.has(story.id))) continue;
    // Search-only feeds (often world news) never make a Today row on their own, like in the app.
    const shown = group.stories.filter((story) => story.kind !== "searchOnly");
    if (shown.length === 0) continue;
    if (hasFolds && group.outlets.length >= 2 && now - group.latestAt < foldingSoonFor) {
      const pick = [...shown].sort((a, b) => leanOrder.indexOf(a.lean) - leanOrder.indexOf(b.lean))[0];
      foldingSoon.push(headlineJSON(pick, group.outlets.length));
    } else {
      moreHeadlines.push(headlineJSON(shown[0], group.outlets.length));
    }
  }
  const newestFirst = (a: { publishedAt: string }, b: { publishedAt: string }) => b.publishedAt.localeCompare(a.publishedAt);
  return {
    country,
    hasFolds,
    generatedAt: new Date(now).toISOString(),
    dailyFold: folds.find((fold) => fold.isDaily) ?? null,
    folds,
    foldingSoon: foldingSoon.sort(newestFirst),
    moreHeadlines: moreHeadlines.sort(newestFirst).slice(0, 100),
  };
}

/** A saved Today answer older than this is made again when asked for (normally runs keep it fresh). */
const savedTodayFor = 10 * 60 * 1000;

/** Makes a country's Today answer and saves it for the app's requests. Returns the answer's JSON. */
async function saveToday(db: D1Database, country: string): Promise<string> {
  const body = JSON.stringify(await today(db, country));
  await db
    .prepare("INSERT INTO today_answers (country, json, made_at) VALUES (?, ?, ?) ON CONFLICT (country) DO UPDATE SET json = excluded.json, made_at = excluded.made_at")
    .bind(country, body, Date.now())
    .run();
  return body;
}

/** Makes Today again for the UK and Ireland, after a run that changed something. */
async function refreshToday(db: D1Database): Promise<void> {
  for (const country of foldedCountries) await saveToday(db, country);
}

// MARK: - Stories (step 1)

/** GET /v1/stories?country=gb */
async function stories(db: D1Database, country: string) {
  const { results } = await db
    .prepare(
      `SELECT id, country, outlet, lean, kind, title, description, link, image_url, category, is_world, published_at, collected_at
       FROM stories WHERE country = ? ORDER BY published_at DESC LIMIT 100`,
    )
    .bind(country)
    .all<Record<string, string | number | null>>();
  return {
    country,
    count: results.length,
    stories: results.map((row) => ({
      id: row.id,
      country: row.country,
      outlet: row.outlet,
      lean: row.lean,
      kind: row.kind,
      title: row.title,
      description: row.description,
      link: row.link,
      imageURL: row.image_url,
      category: row.category,
      isWorld: row.is_world === 1,
      publishedAt: new Date(row.published_at as number).toISOString(),
      collectedAt: new Date(row.collected_at as number).toISOString(),
    })),
  };
}

// MARK: - Health

/** GET /v1/health */
async function health(db: D1Database) {
  const lastRun = await db.prepare("SELECT * FROM runs ORDER BY id DESC LIMIT 1").first<Record<string, string | number>>();
  const { results: perCountry } = await db
    .prepare("SELECT country, COUNT(*) AS stories FROM stories GROUP BY country ORDER BY country")
    .all<{ country: string; stories: number }>();
  const minutesAgo = lastRun ? Math.round((Date.now() - (lastRun.finished_at as number)) / 60_000) : null;

  const today = ukDate();
  const usage = await db
    .prepare("SELECT * FROM claude_usage WHERE day = ?")
    .bind(today)
    .first<{ requests: number; input_tokens: number; output_tokens: number; cache_write_tokens: number; cache_read_tokens: number; folds_made: number; folds_failed: number }>();
  const tokensOfRow = (row: { input_tokens: number; output_tokens: number; cache_write_tokens: number; cache_read_tokens: number } | null): Tokens => ({
    input: row?.input_tokens ?? 0, output: row?.output_tokens ?? 0, cacheWrite: row?.cache_write_tokens ?? 0, cacheRead: row?.cache_read_tokens ?? 0,
  });
  const totals = tokensOfRow(usage);
  const { results: byKind } = await db
    .prepare("SELECT kind, requests, input_tokens, output_tokens, cache_write_tokens, cache_read_tokens FROM claude_usage_by_kind WHERE day = ? ORDER BY kind")
    .bind(today)
    .all<{ kind: string; requests: number; input_tokens: number; output_tokens: number; cache_write_tokens: number; cache_read_tokens: number }>();
  // Clues go through the Batches API, at half price.
  const priceFactor = (kind: string) => (kind === "clues" ? 0.5 : 1);
  const cluesRow = byKind.find((row) => row.kind === "clues") ?? null;
  const dollars = (value: number) => Math.round(value * 10_000) / 10_000;
  const { results: foldsPerCountry } = await db
    .prepare("SELECT country, COUNT(*) AS folds FROM folds WHERE status = 'ok' GROUP BY country ORDER BY country")
    .all<{ country: string; folds: number }>();

  const cap = await todaysCap(db);
  const used = usage?.requests ?? 0;
  return {
    // "ok" if news was collected in the last 30 minutes (two runs), otherwise something is wrong.
    status: minutesAgo !== null && minutesAgo <= 10 ? "ok" : "stale",
    // Shown once 80% of today's Claude cap is used (null until then).
    capWarning: used >= cap
      ? `Daily Claude cap reached: ${used} of ${cap} requests used. Nothing new is made until midnight UK time.`
      : used >= Math.ceil(cap * capWarningShare)
        ? `${Math.round((used / cap) * 100)}% of today's Claude cap used: ${used} of ${cap} requests. New requests stop at ${cap} until midnight UK time.`
        : null,
    lastCollection: lastRun
      ? {
          finishedAt: new Date(lastRun.finished_at as number).toISOString(),
          minutesAgo,
          tookSeconds: Math.round(((lastRun.finished_at as number) - (lastRun.started_at as number)) / 100) / 10,
          feeds: lastRun.feeds_total,
          // Feeds with something new this run (the rest said "not modified", were paused, or failed).
          feedsChanged: lastRun.feeds_changed,
          feedsPaused: lastRun.feeds_paused,
          feedsFailed: lastRun.feeds_failed,
          storiesFound: lastRun.stories_found,
          storiesNew: lastRun.stories_new,
          failedFeeds: JSON.parse(lastRun.failed_feeds as string),
        }
      : null,
    totalStories: perCountry.reduce((total, row) => total + row.stories, 0),
    storiesPerCountry: Object.fromEntries(perCountry.map((row) => [row.country, row.stories])),
    // Today's Claude use (UK day). The cap resets at midnight UK time.
    today: {
      day: today,
      foldsMade: usage?.folds_made ?? 0,
      foldsSkipped: usage?.folds_failed ?? 0,
      claudeRequests: used,
      // Today's cap (300, unless today has a one-day override), and how much of it is used.
      claudeRequestCap: cap,
      claudeCapUsedPercent: Math.round((used / cap) * 100),
      inputTokens: totals.input,
      outputTokens: totals.output,
      cachedTokensWritten: totals.cacheWrite,
      cachedTokensRead: totals.cacheRead,
      totalTokens: totals.input + totals.output + totals.cacheWrite + totals.cacheRead,
      estimatedCostUSD: dollars(costOf(totals) - costOf(tokensOfRow(cluesRow)) / 2),
    },
    // Today's Claude use per kind of work: fold, simple (Explain Simply), clues (Guess the Side), europe.
    todayByKind: Object.fromEntries(
      byKind.map((row) => [
        row.kind,
        {
          requests: row.requests,
          inputTokens: row.input_tokens,
          outputTokens: row.output_tokens,
          cachedTokensWritten: row.cache_write_tokens,
          cachedTokensRead: row.cache_read_tokens,
          estimatedCostUSD: dollars(costOf(tokensOfRow(row), priceFactor(row.kind))),
        },
      ]),
    ),
    foldsPerCountry: Object.fromEntries(foldsPerCountry.map((row) => [row.country, row.folds])),
  };
}

// MARK: - The job

/** Both jobs now, one after the other (for testing, from /v1/admin/run). */
async function runJob(env: Env) {
  const collection = await collect(env.DB);
  return { collection, ...(await foldJob(env)) };
}

/** A job that makes Folds gives up its lock after this long at the latest (if it crashed). */
const foldLockFor = 15 * 60 * 1000;

/**
 * The 5-minute job: make Folds from the news collected so far, pick the Daily Fold from 06:00 UK time,
 * then the extras (embeddings, How Europe sees it, clues). Skipped if the last one is still running,
 * so the same story is never folded by two runs at once.
 */
async function foldJob(env: Env) {
  const now = Date.now();
  const locked = await env.DB
    .prepare(
      `INSERT INTO job_locks (name, until) VALUES ('folds', ?)
       ON CONFLICT (name) DO UPDATE SET until = excluded.until WHERE job_locks.until < ?
       RETURNING until`,
    )
    .bind(now + foldLockFor, now)
    .first();
  if (!locked) {
    console.log("[Folds] the last run is still going: skipping this one");
    return { skipped: "the last run is still going" };
  }
  try {
    const folds = await makeFolds(env);
    const daily = await pickDailyFolds(env);
    // Today first (new Folds show straight away), then the extras, then Today again for their Europe views.
    await refreshToday(env.DB);
    const extras = await makeExtras(env);
    if ((extras.europe as { written?: number } | undefined)?.written) await refreshToday(env.DB);
    return { folds, daily, extras };
  } finally {
    await env.DB.prepare("DELETE FROM job_locks WHERE name = 'folds'").run();
  }
}

/**
 * After the Folds: multilingual embeddings for new headlines from every country (so "How Europe sees
 * it" can find coverage abroad), then "How Europe sees it" for new international Folds (prepared in
 * advance, so it opens instantly; each is checked again once, 6 hours later), then Guess the Side
 * clues (through the Batches API). Explain Simply, and How Europe sees it for other Folds, are made on
 * demand (POST /v1/folds/{id}/simple and /europe).
 */
async function makeExtras(env: Env) {
  const done: Record<string, unknown> = {};
  if (!env.ANTHROPIC_API_KEY) return done;
  const client = makeClient(env.ANTHROPIC_API_KEY);
  const steps: Array<[string, () => Promise<unknown>]> = [
    ["embeddings", () => embedNewHeadlines(env)],
    ["europe", () => makeEuropeViews(client, env)],
    ["clues", () => makeClues(client, env.DB)],
  ];
  for (const [name, step] of steps) {
    try {
      done[name] = await step();
    } catch (error) {
      if (error instanceof DailyCapReached) {
        console.warn(`[Extras] ${error.message}: ${name} and later steps wait until midnight (UK time)`);
        done[name] = "daily cap reached";
        break;
      }
      console.error(`[Extras] ${name} failed: ${describe(error)}`);
      done[name] = `failed: ${describe(error)}`;
    }
  }
  return done;
}

// MARK: - On demand: Explain Simply and How Europe sees it

/** Requests in progress in this server copy, by Fold, so two people asking at once share one Claude request. */
const making = new Map<string, Promise<unknown>>();

/** Runs `make` once per key at a time: a second request for the same thing waits for the first one. */
async function once(key: string, make: () => Promise<unknown>): Promise<void> {
  const running = making.get(key) ?? make().finally(() => making.delete(key));
  making.set(key, running);
  await running;
}

/** POST /v1/folds/{id}/simple: the saved simple version, or a new one (made, saved for everyone, returned). */
async function simpleOnDemand(env: Env, id: string): Promise<Response> {
  const read = () => env.DB.prepare("SELECT simple_json FROM folds WHERE id = ? AND status = 'ok'").bind(id).first<{ simple_json: string | null }>();
  let row = await read();
  if (!row) return error("Not found.", 404);
  if (row.simple_json === null) {
    await once(`simple:${id}`, () => makeSimpleVersions(makeClient(env.ANTHROPIC_API_KEY!), env.DB, id));
    row = await read();
  }
  const simple = row?.simple_json ? JSON.parse(row.simple_json) : null;
  if (!simple || simple.skipped) return error("A simple version couldn't be made for this Fold.", 422);
  return json(JSON.stringify({ foldID: id, simple }));
}

/** The saved Europe view for a Fold, as the app gets it, or `null`. */
async function savedEuropeView(db: D1Database, id: string) {
  const row = await db
    .prepare("SELECT view_json, updated_at FROM europe_views WHERE fold_id = ? AND view_json IS NOT NULL")
    .bind(id)
    .first<{ view_json: string; updated_at: number }>();
  return row ? { foldID: id, updatedAt: new Date(row.updated_at).toISOString(), ...JSON.parse(row.view_json) } : null;
}

/**
 * POST /v1/folds/{id}/europe: the saved view, or a new one. A saved view due its one check (6 hours
 * after it was made) is returned straight away and checked for new countries in the background.
 * 404 means there's no view to make (no coverage abroad yet).
 *
 * With `Accept: application/x-ndjson`, the answer is a stream of JSON lines, so a view being made shows
 * up part by part: {"type":"bigPicture",…} and {"type":"country",…} as soon as Claude has written them,
 * then always one last line: {"type":"view","view":{…}} (the checked, saved view, which replaces the
 * parts), {"type":"none"} (searched, no coverage abroad) or {"type":"busy"} (the daily cap is reached).
 */
async function europeOnDemand(env: Env, ctx: ExecutionContext, id: string, streams: boolean): Promise<Response> {
  const exists = await env.DB.prepare("SELECT 1 FROM folds WHERE id = ? AND status = 'ok'").bind(id).first();
  if (!exists) return error("Not found.", 404);
  const make = (onPart?: (part: EuropePart) => void) =>
    once(`europe:${id}`, () => makeEuropeViews(makeClient(env.ANTHROPIC_API_KEY!), env, id, onPart));
  const fresh = await europeViewIsFresh(env.DB, id);
  const saved = await savedEuropeView(env.DB, id);
  if (saved) {
    if (!fresh) ctx.waitUntil(make().catch((caught) => console.error("[Europe] background check failed:", describe(caught))));
    return streams ? lines([{ type: "view", view: saved }]) : json(JSON.stringify(saved));
  }
  if (!streams) {
    if (!fresh) await make();
    const made = await savedEuropeView(env.DB, id);
    return made ? json(JSON.stringify(made)) : error("Not covered elsewhere yet.", 404);
  }

  // Streamed: the lines are written while the view is made (the Worker keeps running until it's done).
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();
  const encoder = new TextEncoder();
  const send = (line: unknown) => writer.write(encoder.encode(JSON.stringify(line) + "\n")).catch(() => {});
  ctx.waitUntil(
    (async () => {
      try {
        if (!fresh) await make((part) => send(part));
        const made = await savedEuropeView(env.DB, id);
        await send(made ? { type: "view", view: made } : { type: "none" });
      } catch (caught) {
        if (!(caught instanceof DailyCapReached)) console.error("[Europe] streamed view failed:", describe(caught));
        await send({ type: "busy" });
      } finally {
        await writer.close().catch(() => {});
      }
    })(),
  );
  return new Response(readable, { headers: { "Content-Type": "application/x-ndjson; charset=utf-8", "Cache-Control": "no-store" } });
}

/** JSON lines (one JSON value per line), as a finished answer. */
function lines(values: unknown[]): Response {
  return new Response(values.map((value) => JSON.stringify(value) + "\n").join(""), {
    headers: { "Content-Type": "application/x-ndjson; charset=utf-8", "Cache-Control": "no-store" },
  });
}

export default {
  /** Answers web requests from the app (and from your Terminal). */
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(request.url);

    // At most 60 requests a minute from one IP address.
    if (env.RATE_LIMITER) {
      const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
      const { success } = await env.RATE_LIMITER.limit({ key: ip });
      if (!success) return error("Too many requests. Please wait a minute.", 429);
    }

    try {
      // Running the job by hand (for testing): only with the admin key.
      if (url.pathname === "/v1/admin/run") {
        if (request.method !== "POST") return error("Use POST.", 405);
        if (!hasKey(request, "X-Evenfold-Admin-Key", env.ADMIN_KEY)) return error("Missing or wrong admin key.", 401);
        return json(JSON.stringify(await runJob(env), null, 2));
      }

      // The one-time cleanup of duplicate Folds: only with the admin key.
      if (url.pathname === "/v1/admin/merge-duplicates") {
        if (request.method !== "POST") return error("Use POST.", 405);
        if (!hasKey(request, "X-Evenfold-Admin-Key", env.ADMIN_KEY)) return error("Missing or wrong admin key.", 401);
        if (!env.ANTHROPIC_API_KEY) return error("ANTHROPIC_API_KEY isn't set.", 500);
        const merges = await mergeExistingDuplicates(makeClient(env.ANTHROPIC_API_KEY), env, foldCountries(env));
        recentAnswers.clear();
        return json(JSON.stringify({ merges }, null, 2));
      }

      // Everything else needs the app's key.
      if (!hasKey(request, "X-Evenfold-Key", env.APP_KEY)) return error("Missing or wrong X-Evenfold-Key.", 401);

      // Made on demand: these can ask Claude, so they have a stricter limit and count towards the daily cap.
      const onDemand = url.pathname.match(/^\/v1\/folds\/([\w-]+)\/(simple|europe)$/);
      if (onDemand && request.method === "POST") {
        if (env.CLAUDE_LIMITER) {
          const { success } = await env.CLAUDE_LIMITER.limit({ key: request.headers.get("CF-Connecting-IP") ?? "unknown" });
          if (!success) return error("Too many requests. Please wait a minute.", 429);
        }
        if (!env.ANTHROPIC_API_KEY) return error("The server isn't set up to make this.", 503);
        try {
          return onDemand[2] === "simple" ? await simpleOnDemand(env, onDemand[1]) : await europeOnDemand(env, ctx, onDemand[1], (request.headers.get("Accept") ?? "").includes("application/x-ndjson"));
        } catch (caught) {
          if (caught instanceof DailyCapReached) return error("Evenfold is busy right now. Please try again later.", 503);
          throw caught;
        }
      }

      if (request.method !== "GET") return error("Only GET requests are supported.", 405);

      if (url.pathname === "/v1/today") {
        const country = (url.searchParams.get("country") ?? "").toLowerCase();
        if (!countryCodes.has(country) || country === "europe") {
          return error("Unknown country. Use a two-letter code like ?country=gb.", 400);
        }
        // The UK and Ireland: the saved answer (made after each run), so this costs almost nothing.
        if (foldedCountries.includes(country)) {
          const saved = await env.DB.prepare("SELECT json, made_at FROM today_answers WHERE country = ?").bind(country).first<{ json: string; made_at: number }>();
          if (saved && Date.now() - saved.made_at < savedTodayFor) return json(saved.json);
          return json(await saveToday(env.DB, country));
        }
        return cached(`today:${country}`, () => today(env.DB, country));
      }
      if (url.pathname === "/v1/folds") {
        const country = (url.searchParams.get("country") ?? "").toLowerCase();
        if (!countryCodes.has(country) || country === "europe") {
          return error("Unknown country. Use a two-letter code like ?country=gb.", 400);
        }
        return cached(`folds:${country}`, () => folds(env.DB, country));
      }
      const europeMatch = url.pathname.match(/^\/v1\/folds\/([\w-]+)\/europe$/);
      if (europeMatch) {
        return cached(`europe:${europeMatch[1]}`, async () => {
          const row = await env.DB
            .prepare("SELECT view_json, updated_at FROM europe_views WHERE fold_id = ? AND view_json IS NOT NULL")
            .bind(europeMatch[1])
            .first<{ view_json: string; updated_at: number }>();
          return row ? { foldID: europeMatch[1], updatedAt: new Date(row.updated_at).toISOString(), ...JSON.parse(row.view_json) } : null;
        });
      }
      const foldMatch = url.pathname.match(/^\/v1\/folds\/([\w-]+)$/);
      if (foldMatch) {
        return cached(`fold:${foldMatch[1]}`, () => fold(env.DB, foldMatch[1]));
      }
      if (url.pathname === "/v1/stories") {
        const country = (url.searchParams.get("country") ?? "").toLowerCase();
        if (!countryCodes.has(country)) {
          return error("Unknown country. Use a two-letter code like ?country=gb, or ?country=europe.", 400);
        }
        return cached(`stories:${country}`, () => stories(env.DB, country));
      }
      if (url.pathname === "/v1/health") {
        return cached("health", () => health(env.DB));
      }
      return error("Not found. Try /v1/health, /v1/folds?country=gb or /v1/stories?country=gb", 404);
    } catch (caught) {
      console.error("[API]", caught);
      return error("Something went wrong on the server.", 500);
    }
  },

  // The Cron Triggers (wrangler.jsonc): every 2 minutes collects the news (every source on the 10th
  // minute, the fast ones otherwise), every 5 minutes makes Folds.
  async scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    const minute = new Date(controller.scheduledTime).getUTCMinutes();
    if (controller.cron === "*/5 * * * *") {
      ctx.waitUntil(foldJob(env));
      return;
    }
    // New stories: make Today again, so they reach the app within this run.
    ctx.waitUntil(collect(env.DB, minute % 10 === 0 ? "all" : "fast").then((report) => (report.storiesNew > 0 ? refreshToday(env.DB) : undefined)));
  },
} satisfies ExportedHandler<Env>;
