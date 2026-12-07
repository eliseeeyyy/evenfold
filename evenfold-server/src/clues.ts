// "Guess the Side" clues: for headlines from left-side and right-side outlets, a short neutral note
// on the wording choices (which words it picks, what it puts first), written by Claude.
//
// Clues aren't urgent, so they go through Anthropic's Message Batches API at half price:
// 1. Each run first collects any batch that has finished (most finish within an hour) and saves
//    the clues that pass the checks below.
// 2. Then it sends one new batch for headlines that still need a clue: up to 5 requests of 8 headlines.
// A rejected clue is asked for once more, in the next batch, with the reason; if it fails again it's
// saved as empty (never shown, never asked again).
//
// Only headlines in Folds with both sides get one (those are the ones to guess). Claude is never told
// the outlet or its lean, so the clue can't give the answer away; it compares the headline with the
// Fold's neutral headline. A clue is rejected if it names an outlet or a side, says who is right,
// copies the headline, or isn't 1 or 2 complete sentences.
import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { copiedRun, looksCutOff } from "./check";
import { model, recordTokens, reserveRequests, tokensOf } from "./claude";
import type { CheckedFold } from "./fold";

/** Headlines sent in one request. */
const headlinesPerRequest = 8;
/** The most requests in one batch (one batch is sent per run). */
const requestsPerBatch = 5;
/** Left-side and right-side leans: the outlets whose headlines are guessed. */
const sideLeans = new Set(["left", "centreLeft", "centreRight", "right"]);

const ClueAnswer = z.object({
  clues: z.array(z.object({ number: z.number().describe("The headline's number, copied exactly"), clue: z.string() })),
});

const instructions = `You write short clues for a news game where players guess which way an outlet leans.

For each numbered headline you get the story's neutral headline and the outlet's own headline.
Write one clue of 1 or 2 short sentences about the outlet's wording choices: which words it chooses,
what it puts first, what it leaves out, or how it describes people, compared with the neutral headline.
Rules:
- Be strictly neutral. Never say whether the outlet is right, wrong, fair, biased or misleading.
- Never name the outlet, its political side, or words like "left", "right", "conservative" or "progressive".
- Don't copy the headline; quote at most one short phrase from it, in quotation marks.
- Every sentence starts with a capital letter and ends with a full stop.`;

/** Words that would give the answer away or take a side. */
const forbidden = /\b(left|right|left-wing|right-wing|leftist|rightist|conservative|progressive|liberal|biased|misleading|wrong|correct|unfair)\b/i;

/** What's wrong with a clue, or `null` if it's fine. */
function problemWith(clue: string, headline: string, outlet: string): string | null {
  const text = clue.trim();
  if (!text) return "it's empty";
  if (looksCutOff(text)) return "it looks cut off (no full stop at the end)";
  const sentences = text.split(/(?<=[.!?])\s+/).filter(Boolean).length;
  if (sentences > 2) return `it has ${sentences} sentences (at most 2)`;
  if (text.toLowerCase().includes(outlet.toLowerCase())) return "it names the outlet";
  const word = text.match(forbidden)?.[0];
  if (word) return `it uses "${word}", which gives away the side or takes one`;
  const copied = copiedRun(text, [headline]);
  if (copied) return `it copies the headline ("${copied}")`;
  return null;
}

/** One headline to write a clue for. `attempts` counts the tries so far; `note` is why the last one failed. */
interface Job {
  link: string;
  country: string;
  outlet: string;
  lean: string;
  headline: string;
  neutralHeadline: string;
  attempts: number;
  note: string | null;
}

/** Saves a clue, or an empty one with the reason (`attempts` says how many tries it has had). */
async function save(db: D1Database, job: Job, clue: string, attempts: number, note: string | null) {
  await db
    .prepare("INSERT OR REPLACE INTO clues (link, country, outlet, lean, headline, clue, created_at, attempts, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")
    .bind(job.link, job.country, job.outlet, job.lean, job.headline, clue, Date.now(), attempts, note)
    .run();
}

/** Collects the batches that have finished and saves their clues. Returns how many were saved and skipped. */
async function collectBatches(client: Anthropic, db: D1Database) {
  let made = 0;
  let rejected = 0;
  const { results: pending } = await db.prepare("SELECT id, jobs, created_at FROM clue_batches").all<{ id: string; jobs: string; created_at: number }>();
  for (const row of pending) {
    const batch = await client.messages.batches.retrieve(row.id);
    if (batch.processing_status !== "ended") {
      // Batches always end within 24 hours; anything older is forgotten (its headlines are asked again).
      if (Date.now() - row.created_at > 25 * 60 * 60 * 1000) await db.prepare("DELETE FROM clue_batches WHERE id = ?").bind(row.id).run();
      continue;
    }
    const jobsByRequest = JSON.parse(row.jobs) as Record<string, Job[]>;
    for await (const result of await client.messages.batches.results(row.id)) {
      const jobs = jobsByRequest[result.custom_id] ?? [];
      // Errored or expired: no clue saved, so these headlines are simply asked for again next run.
      if (result.result.type !== "succeeded") continue;
      const message = result.result.message;
      await recordTokens(db, "clues", tokensOf(message.usage));
      const text = message.content.find((block) => block.type === "text")?.text ?? "";
      let answers = new Map<number, string>();
      try {
        const parsed = ClueAnswer.safeParse(JSON.parse(text));
        if (parsed.success) answers = new Map(parsed.data.clues.map((item) => [item.number, item.clue.trim()]));
      } catch {
        // Not JSON: every clue in this request counts as rejected.
      }
      for (const [index, job] of jobs.entries()) {
        const clue = answers.get(index + 1) ?? "";
        const problem = problemWith(clue, job.headline, job.outlet);
        if (!problem) {
          await save(db, job, clue, job.attempts + 1, null);
          made++;
        } else {
          // Saved empty with the reason: asked once more if this was the first try, otherwise never again.
          await save(db, job, "", job.attempts + 1, problem);
          rejected++;
          if (job.attempts + 1 >= 2) console.warn(`[Clues] skipped "${job.headline}": ${problem}`);
        }
      }
    }
    await db.prepare("DELETE FROM clue_batches WHERE id = ?").bind(row.id).run();
  }
  return { made, rejected };
}

/** Sends one batch for headlines that still need a clue. Returns how many headlines it asked about. */
async function sendBatch(client: Anthropic, db: D1Database): Promise<number> {
  const { results } = await db
    .prepare("SELECT country, fold_json, sources FROM folds WHERE status = 'ok' AND latest_story_at >= ? ORDER BY latest_story_at DESC")
    .bind(Date.now() - 48 * 60 * 60 * 1000)
    .all<{ country: string; fold_json: string; sources: string }>();
  const { results: done } = await db.prepare("SELECT link, clue, attempts, note FROM clues").all<{ link: string; clue: string; attempts: number; note: string | null }>();
  const saved = new Map(done.map((row) => [row.link, row]));
  // Headlines already waiting in a batch aren't asked about twice.
  const { results: pending } = await db.prepare("SELECT jobs FROM clue_batches").all<{ jobs: string }>();
  const waiting = new Set(pending.flatMap((row) => Object.values(JSON.parse(row.jobs) as Record<string, Job[]>).flat().map((job) => job.link)));

  // Left-side and right-side headlines in Folds with both sides: no clue yet, or rejected once.
  const jobs: Job[] = [];
  for (const row of results) {
    const fold = JSON.parse(row.fold_json) as CheckedFold;
    if (!fold.sideA || !fold.sideB) continue;
    for (const source of JSON.parse(row.sources) as Array<{ outlet: string; lean: string; title: string; link: string }>) {
      if (!sideLeans.has(source.lean) || waiting.has(source.link)) continue;
      const previous = saved.get(source.link);
      if (previous && (previous.clue !== "" || previous.attempts >= 2)) continue;
      waiting.add(source.link);
      jobs.push({ link: source.link, country: row.country, outlet: source.outlet, lean: source.lean, headline: source.title,
        neutralHeadline: fold.neutralHeadline, attempts: previous?.attempts ?? 0, note: previous?.note ?? null });
    }
  }
  const queue = jobs.slice(0, headlinesPerRequest * requestsPerBatch);
  if (queue.length === 0) return 0;

  // One request per 8 headlines, all in one batch. Each request counts towards the daily cap.
  const requests: Record<string, Job[]> = {};
  for (let start = 0; start < queue.length; start += headlinesPerRequest) {
    requests[`clues-${start / headlinesPerRequest + 1}`] = queue.slice(start, start + headlinesPerRequest);
  }
  if (!(await reserveRequests(db, Object.keys(requests).length))) {
    console.warn("[Clues] the daily cap is reached: no clue batch until midnight (UK time)");
    return 0;
  }
  const batch = await client.messages.batches.create({
    requests: Object.entries(requests).map(([customID, group]) => ({
      custom_id: customID,
      params: {
        model,
        max_tokens: 4000,
        output_config: { effort: "low", format: zodOutputFormat(ClueAnswer) },
        system: instructions,
        messages: [{
          role: "user",
          content: group
            .map((job, index) => `${index + 1}. Neutral headline: ${job.neutralHeadline}\n   Outlet's headline: ${job.headline}` +
              (job.note ? `\n   (Your last clue was rejected: ${job.note})` : ""))
            .join("\n\n"),
        }],
      },
    })),
  });
  await db.prepare("INSERT INTO clue_batches (id, jobs, created_at) VALUES (?, ?, ?)").bind(batch.id, JSON.stringify(requests), Date.now()).run();
  console.log(`[Clues] sent batch ${batch.id}: ${queue.length} headlines in ${Object.keys(requests).length} requests (${jobs.length - queue.length} wait for the next run)`);
  return queue.length;
}

/** Collects finished clue batches, then sends a new one. Called once per run. */
export async function makeClues(client: Anthropic, db: D1Database) {
  const collected = await collectBatches(client, db);
  const sent = await sendBatch(client, db);
  if (collected.made + collected.rejected > 0) console.log(`[Clues] collected: ${collected.made} clues saved, ${collected.rejected} rejected`);
  return { ...collected, sent };
}
