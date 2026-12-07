// "Explain Simply": each Fold's In short, facts and sides rewritten for a 15-year-old by Claude.
//
// Made on demand: the first time someone opens Explain Simply on a Fold, the app asks the server
// (POST /v1/folds/{id}/simple), which makes it, saves it for everyone, and returns it. The answer is checked like a Fold
// (complete sentences, nothing copied from the articles, the same number of facts); anything wrong
// is sent back once with the reason. A Fold whose simple version still fails is marked as skipped,
// so it isn't tried every 15 minutes. When a Fold is remade, its simple version is made again.
import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { copiedRun, looksCutOff } from "./check";
import { ask, cachedSystem, model } from "./claude";
import type { CheckedFold } from "./fold";

/** Folds sent in one request. */
const foldsPerRequest = 5;
/** The most requests per run, so the rest wait for the next run. */
const requestsPerRun = 8;

const SimpleSide = z.object({ label: z.string(), summary: z.string() });
const SimpleAnswer = z.object({
  folds: z.array(
    z.object({
      id: z.string().describe("The briefing's id, copied exactly"),
      inShort: z.string(),
      facts: z.array(z.string()),
      sideA: SimpleSide.nullable(),
      sideB: SimpleSide.nullable(),
    }),
  ),
});

/** A Fold's simple version, as saved with it and sent to the app. */
export type SimpleVersion = Omit<z.infer<typeof SimpleAnswer>["folds"][number], "id">;

const instructions = `You rewrite neutral news briefings so a 15-year-old can easily understand them.

For each briefing, rewrite inShort, every fact, and both sides (label and summary):
- Short sentences (under 15 words where possible), and everyday words.
- When a hard word or name needs explaining, explain it in brackets straight after it, for example \
"coalition (a group of parties that govern together)".
- Keep exactly the same meaning. Never add facts, names, numbers, quotes or opinions, and never leave one out.
- Keep the same number of facts, in the same order.
- Stay strictly neutral, like the original. Keep "X said that…" for claims.
- If a side is null in the original, keep it null.
- Every sentence starts with a capital letter and ends with a full stop.
- Copy each briefing's id exactly.`;

interface Job {
  id: string;
  fold: CheckedFold;
  headlines: string[];
}

/** What's wrong with one simple version, or an empty list. */
function problemsWith(original: CheckedFold, simple: SimpleVersion, headlines: string[]): string[] {
  const problems: string[] = [];
  if (simple.facts.length !== original.facts.length) {
    problems.push(`it has ${simple.facts.length} facts but the original has ${original.facts.length}`);
  }
  if (Boolean(simple.sideA) !== Boolean(original.sideA) || Boolean(simple.sideB) !== Boolean(original.sideB)) {
    problems.push("its sides must be null exactly when the original's are");
  }
  const sentences = [simple.inShort, ...simple.facts, simple.sideA?.summary ?? "", simple.sideB?.summary ?? ""].filter(Boolean);
  for (const sentence of sentences) {
    if (looksCutOff(sentence)) problems.push(`"${sentence}" looks cut off (no full stop at the end)`);
    const copied = copiedRun(sentence, headlines);
    if (copied) problems.push(`"${sentence}" copies 8 or more words in a row from an outlet's headline ("${copied}")`);
  }
  return problems;
}

/** Sends these Folds to Claude and returns the simple versions that came back, by Fold ID. */
async function simplify(client: Anthropic, db: D1Database, jobs: Job[], notes: Map<string, string[]>) {
  const briefings = jobs.map((job) => ({
    id: job.id,
    inShort: job.fold.inShort,
    facts: job.fold.facts,
    sideA: job.fold.sideA,
    sideB: job.fold.sideB,
    ...(notes.has(job.id) ? { problemsLastTime: notes.get(job.id) } : {}),
  }));
  const response = await ask(
    client,
    db,
    {
      model,
      max_tokens: 8000,
      output_config: { effort: "low", format: zodOutputFormat(SimpleAnswer) },
      system: cachedSystem(instructions),
      messages: [{ role: "user", content: `Rewrite these briefings (JSON):\n${JSON.stringify(briefings, null, 1)}` }],
    },
    `simple · ${jobs.length} Folds${notes.size > 0 ? " · second try" : ""}`,
    "simple",
  );
  return new Map((response.parsed_output?.folds ?? []).map(({ id, ...simple }) => [id, simple as SimpleVersion]));
}

/**
 * Makes the missing simple versions: for one Fold (`onlyID`, when the app asks for it), or for the
 * newest Folds without one (at most `requestsPerRun` requests). Returns how many were saved.
 */
export async function makeSimpleVersions(client: Anthropic, db: D1Database, onlyID?: string): Promise<{ made: number; skipped: number }> {
  const { results } = onlyID
    ? await db
        .prepare("SELECT id, fold_json, sources FROM folds WHERE id = ? AND status = 'ok' AND simple_json IS NULL")
        .bind(onlyID)
        .all<{ id: string; fold_json: string; sources: string }>()
    : await db
        .prepare(
          `SELECT id, fold_json, sources FROM folds
           WHERE status = 'ok' AND simple_json IS NULL AND latest_story_at >= ?
           ORDER BY latest_story_at DESC LIMIT ?`,
        )
        .bind(Date.now() - 48 * 60 * 60 * 1000, foldsPerRequest * requestsPerRun)
        .all<{ id: string; fold_json: string; sources: string }>();
  const save = db.prepare("UPDATE folds SET simple_json = ? WHERE id = ?");
  let made = 0;
  let skipped = 0;

  for (let start = 0; start < results.length; start += foldsPerRequest) {
    const jobs: Job[] = results.slice(start, start + foldsPerRequest).map((row) => ({
      id: row.id,
      fold: JSON.parse(row.fold_json),
      headlines: (JSON.parse(row.sources) as Array<{ title: string }>).map((source) => source.title),
    }));
    let waiting = jobs;
    let notes = new Map<string, string[]>();
    for (let round = 1; round <= 2 && waiting.length > 0; round++) {
      const answers = await simplify(client, db, waiting, notes);
      const failed: Job[] = [];
      notes = new Map();
      for (const job of waiting) {
        const simple = answers.get(job.id);
        const problems = simple ? problemsWith(job.fold, simple, job.headlines) : ["it was missing from the answer"];
        if (simple && problems.length === 0) {
          await save.bind(JSON.stringify(simple), job.id).run();
          made++;
        } else {
          failed.push(job);
          notes.set(job.id, problems);
        }
      }
      waiting = failed;
    }
    // Still wrong after the second try: marked as skipped, so it isn't tried every run.
    for (const job of waiting) {
      console.warn(`[Simple] skipped "${job.fold.neutralHeadline}": ${notes.get(job.id)?.join("; ")}`);
      await save.bind(JSON.stringify({ skipped: notes.get(job.id) ?? [] }), job.id).run();
      skipped++;
    }
  }
  if (results.length > 0) console.log(`[Simple] ${made} simple versions made, ${skipped} skipped`);
  return { made, skipped };
}
