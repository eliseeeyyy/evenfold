// "Guess the Side" clues: for headlines from left-side and right-side outlets, a short neutral note
// on the wording choices (which words it picks, what it puts first), written by Claude.
//
// Only headlines in Folds with both sides get one (those are the ones to guess). Claude is never told
// the outlet or its lean, so the clue can't give the answer away; it compares the headline with the
// Fold's neutral headline. Headlines are sent 8 to a request. A clue is rejected if it names an outlet
// or a side, says who is right, copies the headline, or isn't 1 or 2 complete sentences; rejected
// ones are asked for once more, and if they fail again they're saved as empty (never shown, never retried).
import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { copiedRun, looksCutOff } from "./check";
import { ask, model } from "./claude";
import type { CheckedFold } from "./fold";

/** Headlines sent in one request. */
const headlinesPerRequest = 8;
/** The most requests per run. */
const requestsPerRun = 5;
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

interface Job {
  number: number;
  link: string;
  country: string;
  outlet: string;
  lean: string;
  headline: string;
  neutralHeadline: string;
}

/** Makes clues for headlines that don't have one yet (at most `requestsPerRun` requests). */
export async function makeClues(client: Anthropic, db: D1Database): Promise<{ made: number; skipped: number }> {
  const { results } = await db
    .prepare(
      `SELECT country, fold_json, sources FROM folds
       WHERE status = 'ok' AND latest_story_at >= ? ORDER BY latest_story_at DESC`,
    )
    .bind(Date.now() - 48 * 60 * 60 * 1000)
    .all<{ country: string; fold_json: string; sources: string }>();
  const { results: done } = await db.prepare("SELECT link FROM clues").all<{ link: string }>();
  const hasClue = new Set(done.map((row) => row.link));

  // Every left-side or right-side headline in a Fold with both sides, without a clue yet.
  const jobs: Job[] = [];
  for (const row of results) {
    const fold = JSON.parse(row.fold_json) as CheckedFold;
    if (!fold.sideA || !fold.sideB) continue;
    for (const source of JSON.parse(row.sources) as Array<{ outlet: string; lean: string; title: string; link: string }>) {
      if (!sideLeans.has(source.lean) || hasClue.has(source.link)) continue;
      hasClue.add(source.link);
      jobs.push({ number: jobs.length + 1, link: source.link, country: row.country, outlet: source.outlet, lean: source.lean, headline: source.title, neutralHeadline: fold.neutralHeadline });
    }
  }
  const queue = jobs.slice(0, headlinesPerRequest * requestsPerRun);
  const save = db.prepare("INSERT OR REPLACE INTO clues (link, country, outlet, lean, headline, clue, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)");
  let made = 0;
  let skipped = 0;

  for (let start = 0; start < queue.length; start += headlinesPerRequest) {
    let waiting = queue.slice(start, start + headlinesPerRequest);
    let notes = new Map<number, string>();
    for (let round = 1; round <= 2 && waiting.length > 0; round++) {
      const list = waiting
        .map((job) => `${job.number}. Neutral headline: ${job.neutralHeadline}\n   Outlet's headline: ${job.headline}` +
          (notes.has(job.number) ? `\n   (Your last clue was rejected: ${notes.get(job.number)})` : ""))
        .join("\n\n");
      const response = await ask(
        client,
        db,
        { model, max_tokens: 4000, output_config: { effort: "low", format: zodOutputFormat(ClueAnswer) }, system: instructions,
          messages: [{ role: "user", content: list }] },
        `clues · ${waiting.length} headlines${round === 2 ? " · second try" : ""}`,
        "clues",
      );
      const answers = new Map((response.parsed_output?.clues ?? []).map((item) => [item.number, item.clue.trim()]));
      const failed: Job[] = [];
      notes = new Map();
      for (const job of waiting) {
        const clue = answers.get(job.number) ?? "";
        const problem = problemWith(clue, job.headline, job.outlet);
        if (!problem) {
          await save.bind(job.link, job.country, job.outlet, job.lean, job.headline, clue, Date.now()).run();
          made++;
        } else {
          failed.push(job);
          notes.set(job.number, problem);
        }
      }
      waiting = failed;
    }
    // Still wrong after the second try: saved empty, so it's never shown and never retried.
    for (const job of waiting) {
      console.warn(`[Clues] skipped "${job.headline}": ${notes.get(job.number)}`);
      await save.bind(job.link, job.country, job.outlet, job.lean, job.headline, "", Date.now()).run();
      skipped++;
    }
  }
  if (queue.length > 0) console.log(`[Clues] ${made} clues made, ${skipped} skipped, ${jobs.length - queue.length} waiting`);
  return { made, skipped };
}
