// "How Europe sees it" on the server, for Folds about events abroad (isInternational = true).
//
// 1. Every headline from the last 72 hours gets a multilingual embedding (bge-m3, see vectors.ts),
//    once, so English, German, French, Spanish, Italian and Polish headlines can be compared.
// 2. For each international Fold, the closest headlines from OTHER countries are candidates:
//    similarity 0.56 or more, at most 2 per country and 8 countries. (Tuned on real Folds: the same
//    story in another language scored about 0.57 to 0.80; unrelated stories mostly below 0.55.)
// 3. Claude gets the Fold and the candidates (in their own languages) in one request. It says which
//    countries really cover this story, and writes, in English, the big picture and for each country:
//    the angle, how its outlets framed it, what only they mention, why it matters there, and their
//    main concern. It's checked like a Fold (complete sentences, nothing copied); anything wrong is
//    sent back once. The view is saved with the Fold.
// 4. Each view is checked again every 3 hours, and rewritten only if new countries have joined.
import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { cleanDescription, copiedRun, looksCutOff } from "./check";
import { ask, model } from "./claude";
import type { CheckedFold } from "./fold";
import { embedMultilingual, packVector, similarityOf, unpackVector } from "./vectors";

const hour = 60 * 60 * 1000;
/** Coverage from this long ago counts. */
const lookBack = 72 * hour;
/** How often a view is checked for new countries. */
const recheckAfter = 3 * hour;
/** Candidates must be at least this alike in meaning. */
const minimumSimilarity = 0.56;
const articlesPerCountry = 2;
const maximumCountries = 8;
/** Folds given a (new) view per run, and headlines embedded per run. */
const foldsPerRun = 6;
const headlinesEmbeddedPerRun = 1500;

/** The angles a country's coverage can take (the same list as the app's `EuropeAngle`). */
const angles = ["Economy", "Security", "Energy", "Politics", "Human impact", "Diplomacy", "Other"] as const;

const EuropeAnswer = z.object({
  bigPicture: z.object({
    agreedFacts: z.array(z.string()).describe("1 to 3 short facts most of the countries' outlets report"),
    differences: z.string().describe("1 or 2 sentences on the main difference in focus between countries, naming them"),
  }),
  countries: z.array(
    z.object({
      country: z.string().describe("The two-letter country code, copied exactly"),
      coversStory: z.boolean().describe("True only if this country's articles report the same event as the briefing"),
      angle: z.enum(angles),
      framing: z.string().describe("One sentence on how these outlets frame the story"),
      onlyHere: z.string().describe("One sentence on a detail only these outlets mention"),
      whyItMatters: z.string().describe("One sentence on why the story matters to people in this country"),
      mainConcern: z.string().describe("2 to 5 words naming what these outlets are most concerned about"),
    }),
  ),
});

const instructions = `You compare how news outlets in different European countries cover the same event.
You get a neutral briefing about the event, and articles from outlets in other countries, some in
their own languages (German, French, Spanish, Italian, Polish and others). Read them in any language,
but always write in plain English.

For each country:
- coversStory: true only if its articles report the same event as the briefing. Related stories on the
  same topic don't count. If false, still fill the other fields with short placeholders; they're ignored.
- angle: the one angle its outlets mostly take.
- framing: one neutral sentence on how its outlets frame the story, compared with the briefing.
- onlyHere: one sentence on a detail only these outlets mention.
- whyItMatters: one sentence on why the story matters to people in that country, based only on the articles.
- mainConcern: 2 to 5 words.
Then bigPicture: 1 to 3 short facts most countries report, and 1 or 2 sentences on the main difference
in focus between the countries, naming them (only countries that cover the story).
Rules: be strictly neutral; use only what the articles say (never add facts, names or numbers);
never copy wording from an article (translate and summarise in your own words); every sentence starts
with a capital letter and ends with a full stop; copy each country code exactly.`;

/** A headline from the last 72 hours with its multilingual embedding. */
interface Candidate {
  country: string;
  outlet: string;
  language: string;
  title: string;
  description: string | null;
  link: string;
  publishedAt: number;
  vector: Int8Array;
}

/** One country's part of a saved view, as sent to the app. */
interface CountryView {
  country: string;
  angle: string;
  framing: string;
  onlyHere: string;
  whyItMatters: string;
  mainConcern: string;
  articles: Array<{ outlet: string; language: string; title: string; link: string; publishedAt: string }>;
}

/** The saved view, as sent to the app. */
export interface EuropeView {
  bigPicture: { agreedFacts: string[]; differences: string };
  countries: CountryView[];
}

/** Gives the newest headlines without a multilingual embedding one (at most `headlinesEmbeddedPerRun`). */
async function embedNewHeadlines(env: { DB: D1Database; AI?: Ai }): Promise<number> {
  const { results } = await env.DB
    .prepare("SELECT id, title FROM stories WHERE embedding_m3 IS NULL AND published_at >= ? ORDER BY published_at DESC LIMIT ?")
    .bind(Date.now() - lookBack, headlinesEmbeddedPerRun)
    .all<{ id: string; title: string }>();
  if (results.length === 0) return 0;
  const vectors = await embedMultilingual(env.AI, results.map((row) => row.title));
  const save = env.DB.prepare("UPDATE stories SET embedding_m3 = ? WHERE id = ?");
  const updates = results.flatMap((row, index) => (vectors[index] ? [save.bind(packVector(vectors[index]!), row.id)] : []));
  for (let start = 0; start < updates.length; start += 100) await env.DB.batch(updates.slice(start, start + 100));
  return updates.length;
}

/** What's wrong with a view, as reasons Claude can act on. Empty if it's fine. */
function problemsWith(view: z.infer<typeof EuropeAnswer>, countries: Set<string>, sources: string[]): string[] {
  const problems: string[] = [];
  const check = (name: string, text: string) => {
    if (looksCutOff(text)) problems.push(`${name} looks cut off (no full stop at the end)`);
    const copied = copiedRun(text, sources);
    if (copied) problems.push(`${name} copies an article ("${copied}")`);
  };
  view.bigPicture.agreedFacts.forEach((fact, index) => check(`bigPicture fact ${index + 1}`, fact));
  check("bigPicture differences", view.bigPicture.differences);
  for (const country of view.countries) {
    if (!countries.has(country.country)) problems.push(`"${country.country}" isn't one of the country codes given`);
    if (!country.coversStory) continue;
    check(`${country.country} framing`, country.framing);
    check(`${country.country} onlyHere`, country.onlyHere);
    check(`${country.country} whyItMatters`, country.whyItMatters);
    const words = country.mainConcern.trim().split(/\s+/).length;
    if (words > 6) problems.push(`${country.country} mainConcern has ${words} words (2 to 5)`);
  }
  return problems;
}

/** Asks Claude for the view (once more if it fails the checks). `null` if it can't be written. */
async function writeView(client: Anthropic, db: D1Database, fold: CheckedFold, byCountry: Map<string, Candidate[]>): Promise<EuropeView | null> {
  const articles = [...byCountry.entries()]
    .map(([country, list]) =>
      `Country: ${country.toUpperCase()}\n` +
      list.map((item) => `- ${item.outlet} (${item.language}): ${item.title}` + (cleanDescription(item.description) ? `\n  ${cleanDescription(item.description)!.slice(0, 400)}` : "")).join("\n"),
    )
    .join("\n\n");
  const prompt = `Briefing: ${fold.neutralHeadline}\nIn short: ${fold.inShort}\nFacts:\n${fold.facts.map((fact) => `- ${fact}`).join("\n")}\n\nArticles from other countries:\n${articles}`;
  const sources = [...byCountry.values()].flat().flatMap((item) => [item.title, item.description ?? ""]);
  const codes = new Set([...byCountry.keys()].map((code) => code.toLowerCase()));
  let problems: string[] = [];

  for (let round = 1; round <= 2; round++) {
    const content = round === 1 ? prompt : `${prompt}\n\nYour previous answer had these problems:\n${problems.map((p) => `- ${p}`).join("\n")}\nWrite it all again and fix them.`;
    const response = await ask(
      client,
      db,
      { model, max_tokens: 8000, output_config: { effort: "medium", format: zodOutputFormat(EuropeAnswer) }, system: instructions,
        messages: [{ role: "user", content }] },
      `europe · "${fold.neutralHeadline.slice(0, 50)}" · ${byCountry.size} countries · round ${round}`,
      "europe",
    );
    const answer = response.parsed_output;
    if (!answer) {
      problems = ["the answer was incomplete; keep every part short"];
      continue;
    }
    // Country codes are compared in lowercase (the model may write "DE").
    answer.countries.forEach((country) => (country.country = country.country.toLowerCase()));
    problems = problemsWith(answer, codes, sources);
    if (problems.length > 0) continue;
    const covering = answer.countries.filter((country) => country.coversStory && byCountry.has(country.country));
    if (covering.length === 0) return null;
    return {
      bigPicture: answer.bigPicture,
      countries: covering.map(({ coversStory: _, ...country }) => ({
        ...country,
        articles: byCountry.get(country.country)!.map((item) => ({
          outlet: item.outlet, language: item.language, title: item.title, link: item.link,
          publishedAt: new Date(item.publishedAt).toISOString(),
        })),
      })),
    };
  }
  console.warn(`[Europe] couldn't write a view for "${fold.neutralHeadline}": ${problems.join("; ")}`);
  return null;
}

/** Makes or updates the views for international Folds that need one (at most `foldsPerRun`). */
export async function makeEuropeViews(client: Anthropic, env: { DB: D1Database; AI?: Ai }): Promise<{ written: number; checked: number }> {
  const now = Date.now();
  const embedded = await embedNewHeadlines(env);
  if (embedded > 0) console.log(`[Europe] ${embedded} new headlines embedded (multilingual)`);

  // International Folds without a view, or whose view is due a check.
  const { results: folds } = await env.DB
    .prepare(
      `SELECT folds.id, folds.country, folds.fold_json, europe_views.countries AS seen FROM folds
       LEFT JOIN europe_views ON europe_views.fold_id = folds.id
       WHERE folds.status = 'ok' AND folds.latest_story_at >= ? AND folds.fold_json LIKE '%"isInternational":true%'
         AND (europe_views.fold_id IS NULL OR europe_views.checked_at < ?)
       ORDER BY folds.outlet_count DESC LIMIT ?`,
    )
    .bind(now - 48 * hour, now - recheckAfter, foldsPerRun)
    .all<{ id: string; country: string; fold_json: string; seen: string | null }>();
  if (folds.length === 0) return { written: 0, checked: 0 };

  // Every headline from the last 72 hours, read once for all these Folds.
  const { results: rows } = await env.DB
    .prepare(
      `SELECT country, outlet, language, title, description, link, published_at, embedding_m3 FROM stories
       WHERE published_at >= ? AND embedding_m3 IS NOT NULL AND country != 'europe'`,
    )
    .bind(now - lookBack)
    .all<Record<string, string | number | null>>();
  const candidates: Candidate[] = rows.map((row) => ({
    country: row.country as string, outlet: row.outlet as string, language: row.language as string, title: row.title as string,
    description: row.description as string | null, link: row.link as string, publishedAt: row.published_at as number,
    vector: unpackVector(row.embedding_m3 as string),
  }));
  const foldVectors = await embedMultilingual(env.AI, folds.map((row) => {
    const fold = JSON.parse(row.fold_json) as CheckedFold;
    return `${fold.neutralHeadline} ${fold.inShort}`;
  }));

  let written = 0;
  for (const [index, row] of folds.entries()) {
    const fold = JSON.parse(row.fold_json) as CheckedFold;
    const vector = foldVectors[index];
    if (!vector) continue;
    // The closest headlines from other countries: at most 2 per country, the 8 closest countries.
    const scored = candidates
      .filter((item) => item.country !== row.country)
      .map((item) => ({ item, score: similarityOf(vector, item.vector) }))
      .filter((entry) => entry.score >= minimumSimilarity)
      .sort((a, b) => b.score - a.score);
    const byCountry = new Map<string, Candidate[]>();
    for (const { item } of scored) {
      const list = byCountry.get(item.country) ?? [];
      if (list.length >= articlesPerCountry || (!byCountry.has(item.country) && byCountry.size >= maximumCountries)) continue;
      if (list.some((other) => other.outlet === item.outlet)) continue;
      list.push(item);
      byCountry.set(item.country, list);
    }
    const countries = [...byCountry.keys()].sort();
    const seen = new Set<string>(row.seen ? JSON.parse(row.seen) : []);

    // Fewer than 2 countries, or no new country since the last view: just note the check.
    if (countries.length < 2 || (row.seen !== null && countries.every((code) => seen.has(code)))) {
      await env.DB
        .prepare(
          `INSERT INTO europe_views (fold_id, view_json, countries, checked_at, updated_at) VALUES (?, NULL, ?, ?, ?)
           ON CONFLICT (fold_id) DO UPDATE SET checked_at = excluded.checked_at`,
        )
        .bind(row.id, JSON.stringify(row.seen ? [...seen] : countries), now, now)
        .run();
      continue;
    }
    console.log(`[Europe] "${fold.neutralHeadline}": candidates from ${countries.join(", ")}${row.seen ? " (new countries joined)" : ""}`);
    const view = await writeView(client, env.DB, fold, byCountry);
    await env.DB
      .prepare(
        `INSERT INTO europe_views (fold_id, view_json, countries, checked_at, updated_at) VALUES (?, ?, ?, ?, ?)
         ON CONFLICT (fold_id) DO UPDATE SET view_json = COALESCE(excluded.view_json, europe_views.view_json),
           countries = excluded.countries, checked_at = excluded.checked_at, updated_at = excluded.updated_at`,
      )
      .bind(row.id, view ? JSON.stringify(view) : null, JSON.stringify(countries), now, now)
      .run();
    if (view) {
      written++;
      console.log(`[Europe] view for "${fold.neutralHeadline}": ${view.countries.map((c) => c.country).join(", ")} cover it`);
    }
  }
  return { written, checked: folds.length };
}
