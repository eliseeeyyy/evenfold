// Spotting and merging duplicate Folds: two Folds about the same story, e.g. two Lucy Letby Folds
// whose articles were worded too differently to be grouped together.
//
// Each Fold's neutral headline + "In short" gets an embedding ("meaning" numbers) from Workers AI.
// If a new Fold is very close in meaning to one of the country's Folds from the last 48 hours
// (similarity 0.83 or more), it's the same story: its outlets are added to the existing Fold,
// that Fold is remade once with all of them, and no new Fold is saved.
//
// The 0.83 was tuned on a day of UK Folds: real duplicates scored 0.83 to 0.88 (Letby 0.877,
// Burnham's EU bill 0.850, Meghan Markle 0.830); related but different stories scored 0.81 or less.
import type Anthropic from "@anthropic-ai/sdk";
import { describe, model } from "./claude";
import { makeFold, promptVersion, type CheckedFold } from "./fold";
import { similarity, sourcesOf, type GroupStory, type StoryGroup } from "./group";

/** How alike two Folds must be in meaning to count as the same story. */
export const duplicateSimilarity = 0.83;
/** Folds this recent are compared with a new one. */
const compareWithin = 48 * 60 * 60 * 1000;

/** Prints a "[Merge]" line, so every merge shows in the logs. */
function mergeLog(message: string): void {
  console.log(`[Merge] ${message}`);
}

/** The text a Fold is compared by: its neutral headline and "In short". */
export function foldText(fold: { neutralHeadline: string; inShort: string }): string {
  return `${fold.neutralHeadline} ${fold.inShort}`;
}

/** Embeddings for these texts from Workers AI, or `null` if it's not available. */
export async function embedTexts(ai: Ai | undefined, texts: string[]): Promise<number[][] | null> {
  if (!ai || texts.length === 0) return null;
  try {
    const result = (await ai.run("@cf/baai/bge-small-en-v1.5", { text: texts })) as { data?: number[][] };
    return result.data?.length === texts.length ? result.data : null;
  } catch (error) {
    console.error(`[Merge] Workers AI failed, so duplicates aren't checked this time: ${error instanceof Error ? error.message : error}`);
    return null;
  }
}

/** An embedding as saved in the database: rounded to 4 decimals, which is plenty for comparing. */
export function savedEmbedding(vector: number[] | null): string | null {
  return vector ? JSON.stringify(vector.map((value) => Math.round(value * 1e4) / 1e4)) : null;
}

/** A Fold from the database, as needed for comparing and merging. */
interface FoldRecord {
  id: string;
  fold: CheckedFold;
  storyIDs: string[];
  outlets: string[];
  outletCount: number;
  embedding: number[] | null;
}

/**
 * The country's shown Folds from the last 48 hours, each with its embedding.
 * Folds without one yet (made before this existed) get one now, and it's saved.
 */
async function recentFolds(db: D1Database, ai: Ai | undefined, country: string, exceptID?: string): Promise<FoldRecord[]> {
  const { results } = await db
    .prepare(
      `SELECT id, fold_json, story_ids, outlets, outlet_count, embedding FROM folds
       WHERE country = ? AND status = 'ok' AND latest_story_at >= ? AND id != ?`,
    )
    .bind(country, Date.now() - compareWithin, exceptID ?? "")
    .all<{ id: string; fold_json: string; story_ids: string; outlets: string; outlet_count: number; embedding: string | null }>();
  const records: FoldRecord[] = results.map((row) => ({
    id: row.id,
    fold: JSON.parse(row.fold_json),
    storyIDs: JSON.parse(row.story_ids),
    outlets: JSON.parse(row.outlets),
    outletCount: row.outlet_count,
    embedding: row.embedding ? JSON.parse(row.embedding) : null,
  }));
  const missing = records.filter((record) => !record.embedding);
  const vectors = await embedTexts(ai, missing.map((record) => foldText(record.fold)));
  if (vectors) {
    const save = db.prepare("UPDATE folds SET embedding = ? WHERE id = ?");
    missing.forEach((record, index) => (record.embedding = vectors[index]));
    await db.batch(missing.map((record) => save.bind(savedEmbedding(record.embedding), record.id)));
  }
  return records;
}

/** The recent Fold most alike in meaning, if it's alike enough to be the same story. */
function closest(embedding: number[], records: FoldRecord[]): { record: FoldRecord; score: number } | null {
  let best: { record: FoldRecord; score: number } | null = null;
  for (const record of records) {
    if (!record.embedding) continue;
    const score = similarity(embedding, record.embedding);
    if (score >= duplicateSimilarity && (!best || score > best.score)) best = { record, score };
  }
  return best;
}

/** The saved stories with these IDs, as one group (newest first). Stories older than 72 hours are gone. */
async function groupFromStories(db: D1Database, ids: string[]): Promise<StoryGroup | null> {
  if (ids.length === 0) return null;
  const stories: GroupStory[] = [];
  // D1 allows about 100 values per query, so look them up in batches.
  for (let start = 0; start < ids.length; start += 90) {
    const batch = ids.slice(start, start + 90);
    const { results } = await db
      .prepare(`SELECT id, outlet, lean, kind, title, description, link, published_at FROM stories WHERE id IN (${batch.map(() => "?").join(",")})`)
      .bind(...batch)
      .all<Record<string, string | number | null>>();
    for (const row of results) {
      stories.push({
        id: row.id as string, outlet: row.outlet as string, lean: row.lean as string, kind: row.kind as string,
        title: row.title as string, description: row.description as string | null, link: row.link as string,
        publishedAt: row.published_at as number, embedding: null,
      });
    }
  }
  if (stories.length === 0) return null;
  stories.sort((a, b) => b.publishedAt - a.publishedAt);
  return { stories, outlets: [...new Set(stories.map((story) => story.outlet))], latestAt: stories[0].publishedAt };
}

/**
 * Merges stories into an existing Fold: remakes it once with all the outlets. If the remake fails,
 * the Fold stays as it was, but remembers the new stories, so they aren't folded on their own.
 * Returns true if it was remade.
 */
async function mergeInto(
  client: Anthropic,
  env: { DB: D1Database; AI?: Ai },
  country: string,
  target: FoldRecord,
  extraStoryIDs: string[],
): Promise<boolean> {
  const storyIDs = [...new Set([...target.storyIDs, ...extraStoryIDs])];
  const group = await groupFromStories(env.DB, storyIDs);
  if (!group) return false;
  const outlets = [...new Set([...target.outlets, ...group.outlets])];
  const result = await makeFold(client, env.DB, country, group);
  if (!result.ok) {
    await env.DB
      .prepare("UPDATE folds SET story_ids = ?, outlets = ? WHERE id = ?")
      .bind(JSON.stringify(storyIDs), JSON.stringify(outlets), target.id)
      .run();
    mergeLog(`${country}: remaking "${target.fold.neutralHeadline}" with all outlets failed (${result.reason}); kept it as it was`);
    return false;
  }
  const vectors = await embedTexts(env.AI, [foldText(result.fold)]);
  await env.DB
    .prepare(
      `UPDATE folds SET fold_json = ?, story_ids = ?, outlets = ?, sources = ?, outlet_count = ?, latest_story_at = ?,
         model = ?, embedding = ?, prompt_version = ?, input_tokens = input_tokens + ?, output_tokens = output_tokens + ?,
         failed_at = NULL, retried = 0, simple_json = NULL, updated_at = ? WHERE id = ?`,
    )
    .bind(
      JSON.stringify(result.fold), JSON.stringify(storyIDs), JSON.stringify(outlets), JSON.stringify(sourcesOf(group, result.outlets)),
      result.outlets.length, group.latestAt, model, savedEmbedding(vectors?.[0] ?? null), promptVersion,
      result.inputTokens, result.outputTokens, Date.now(), target.id,
    )
    .run();
  mergeLog(`${country}: remade "${result.fold.neutralHeadline}" with ${result.outlets.length} outlets (${result.outlets.join(", ")})`);
  return true;
}

/**
 * Before a NEW Fold is saved: is it the same story as one of the country's recent Folds?
 * If so, merges the new group's stories into that Fold (remade once with all outlets) and returns
 * true: the new Fold must not be saved. Returns false (save it as usual) otherwise.
 * Also returns the new Fold's embedding, to save with it.
 */
export async function mergeIfDuplicate(
  client: Anthropic,
  env: { DB: D1Database; AI?: Ai },
  country: string,
  fold: CheckedFold,
  group: StoryGroup,
): Promise<{ merged: boolean; embedding: number[] | null }> {
  const vectors = await embedTexts(env.AI, [foldText(fold)]);
  const embedding = vectors?.[0] ?? null;
  if (!embedding) return { merged: false, embedding };
  const match = closest(embedding, await recentFolds(env.DB, env.AI, country));
  if (!match) return { merged: false, embedding };
  mergeLog(
    `${country}: new "${fold.neutralHeadline}" is the same story as "${match.record.fold.neutralHeadline}" ` +
      `(similarity ${match.score.toFixed(3)}): merging its outlets into the existing Fold`,
  );
  try {
    await mergeInto(client, env, country, match.record, group.stories.map((story) => story.id));
  } catch (error) {
    mergeLog(`${country}: merge failed (${describe(error)}); the new outlets are left for the next run`);
  }
  return { merged: true, embedding };
}

/**
 * One-time cleanup: merges the duplicates already saved. For each pair of a country's recent Folds
 * that are the same story, the one with more outlets is kept and remade with both groups' stories,
 * the other is deleted, and a Daily Fold pointing at it moves to the kept one.
 */
export async function mergeExistingDuplicates(
  client: Anthropic,
  env: { DB: D1Database; AI?: Ai },
  countries: string[],
): Promise<Array<{ country: string; kept: string; removed: string; score: number; remade: boolean }>> {
  const merges: Array<{ country: string; kept: string; removed: string; score: number; remade: boolean }> = [];
  for (const country of countries) {
    // Most outlets first, so each duplicate joins the biggest Fold of its story.
    const records = (await recentFolds(env.DB, env.AI, country)).sort((a, b) => b.outletCount - a.outletCount);
    const removed = new Set<string>();
    for (const keep of records) {
      if (removed.has(keep.id) || !keep.embedding) continue;
      const duplicates = records.filter(
        (other) => other.id !== keep.id && !removed.has(other.id) && other.embedding && similarity(keep.embedding!, other.embedding) >= duplicateSimilarity,
      );
      if (duplicates.length === 0) continue;
      for (const duplicate of duplicates) {
        const score = similarity(keep.embedding, duplicate.embedding!);
        mergeLog(`${country}: "${duplicate.fold.neutralHeadline}" is the same story as "${keep.fold.neutralHeadline}" (similarity ${score.toFixed(3)}): merging`);
        removed.add(duplicate.id);
      }
      const remade = await mergeInto(client, env, country, keep, duplicates.flatMap((duplicate) => duplicate.storyIDs));
      for (const duplicate of duplicates) {
        await env.DB.prepare("UPDATE daily_folds SET fold_id = ? WHERE fold_id = ?").bind(keep.id, duplicate.id).run();
        await env.DB.prepare("DELETE FROM folds WHERE id = ?").bind(duplicate.id).run();
        merges.push({ country, kept: keep.fold.neutralHeadline, removed: duplicate.fold.neutralHeadline, score: similarity(keep.embedding, duplicate.embedding!), remade });
      }
    }
  }
  return merges;
}
