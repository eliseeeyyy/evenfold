// Making one Fold from one story group with Claude Haiku.
//
// 1. Tidy the articles: no HTML, and cut-off descriptions are left out (see check.ts).
// 2. Ask Claude for the Fold as JSON in a fixed shape (structured outputs: the API makes sure
//    the answer matches the schema below, so it can always be read).
// 3. If Claude says the articles are about related but different events, it names the main
//    event and the outlets that cover it, and the Fold is written again from only those outlets.
// 4. Check it with the app's rules. If something's wrong, ask once more, saying what was wrong.
//    If it's still wrong, the group is skipped (and remembered, so it isn't tried every 15 minutes).
// Claude asks at most twice per group.
import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { appearsIn, cleanDescription, copiedRun, factProblem, sentenceProblem } from "./check";
import { ask, cachedSystem, model } from "./claude";
import { keywords, type StoryGroup } from "./group";

// MARK: - The shape Claude answers in (the same fields as the app's Fold)

const Side = z.object({
  label: z.string().describe('A short neutral label for this side\'s framing, e.g. "Focus on costs"'),
  summary: z.string().describe("2 or 3 sentences on how these outlets frame the story"),
});

const FoldAnswer = z.object({
  isSameEvent: z.boolean().describe("True only if every article reports the same specific event"),
  mainEvent: z.string().describe("The one event most of the articles report, in a few words"),
  mainEventOutlets: z.array(z.string()).describe("The outlets whose articles report the main event, names copied exactly"),
  neutralHeadline: z.string().describe("What happened, in plain neutral words, under 12 words"),
  inShort: z.string().describe("One neutral sentence under 25 words that sums up the story"),
  category: z.enum(["Politics", "Economy", "Society", "Climate", "Health", "Justice", "World", "Technology", "Sport", "Culture"]),
  facts: z.array(z.string()).describe("1 to 4 complete, neutral sentences, each under 20 words, each saying something new"),
  sideA: Side.nullable().describe("How the left-leaning outlets frame it, or null"),
  sideB: Side.nullable().describe("How the right-leaning outlets frame it, or null"),
  wordsTheyUsed: z
    .array(z.object({ sideA: z.string(), sideB: z.string() }))
    .describe("Up to 3 pairs of words the two sides use for the same thing, copied exactly from their headlines"),
  whyItMatters: z.string().nullable().describe("One sentence on why the story matters to readers, or null"),
  hardTerms: z
    .array(z.object({ word: z.string(), meaning: z.string() }))
    .describe("Up to 4 terms a 15-year-old might not know, each with a one-sentence meaning"),
  isInternational: z.boolean().describe("True if the story is mainly about events outside this country"),
});

/** A Fold as Claude wrote it (after the checks). */
export type FoldContent = z.infer<typeof FoldAnswer>;

/** A finished, checked Fold, plus which outlets are on each side. */
export interface CheckedFold extends FoldContent {
  sideAOutlets: string[];
  sideBOutlets: string[];
}

// MARK: - The instructions (the same rules as the app's FoldGenerator)

const instructions = `You are the news briefing assistant in Evenfold, a news app. You summarise real news reports, \
which can involve sensitive topics such as crime, war, abuse or political scandals, in a calm and factual way.

You turn several news articles about the same event into a short, neutral briefing.

Rules:
- Be strictly neutral. Never say or hint which side is right.
- neutralHeadline: what happened, in plain neutral words, under 12 words. No loaded or emotional words, \
no predictions, and no claims made by only one side. Never copy an outlet's headline.
- inShort: one neutral sentence under 25 words that sums up the story.
- Use only the information in the articles provided. Never invent facts, names, quotes or numbers.
- facts: 1 to 4 facts. Write only as many as the articles really support: 1 fact is fine if the articles \
only support one real fact. Never rephrase the same fact twice; each fact must add something new. Each fact is one complete, standalone sentence under 20 words, starting with a \
capital letter and ending with a full stop, in plain neutral words of your own. Never copy wording from \
any outlet: never reuse 8 or more words in a row from an article.
- Only include things that can be checked: who said or did what, and when. \
Prefer facts reported by at least 2 different outlets.
- No opinions, predictions, or claims about what "would be better". No conditional phrases such as \
"would be", "should", "could be" or "better if". No loaded words such as "slumped", "firmly" or "slammed".
- If someone made a claim, write it as "X said that…".
- Each fact must describe what happened in this story, or what someone said or did in it. \
Never write facts about the news coverage itself (for example "Both outlets reported…" or \
"The remarks were reported by…"), and never write plain background facts (for example \
"X is the head of MI6"). Put background like that into hardTerms instead.
- Each fact must contain something specific: what was said, a number, a decision, a place or an action. \
Never write that someone "commented", "made comments", "spoke about" or "responded to" something \
without saying what they said or did.
- sideA describes how the left-leaning outlets frame the story, and sideB how the right-leaning outlets \
frame it, each with a short label and 2 or 3 sentences, fairly and in the same calm tone. \
When you are told there are no outlets on both sides, set sideA and sideB to null.
- wordsTheyUsed: up to 3 pairs where the left-leaning (sideA) and right-leaning (sideB) outlets use \
different words for the same thing, for example "reform" and "cuts". Copy each word or short phrase exactly \
as it appears in that side's headlines. Never invent or reword them. If there are no clear pairs, or no \
outlets on both sides, leave the list empty.
- whyItMatters: one neutral sentence on why the story matters to people in the country, or null if it isn't clear.
- hardTerms: up to 4 words, short phrases, people or organisations from your briefing that a 15-year-old \
might not know, for example "coalition", "referendum" or a person's job ("Blaise Metreweli": the head of MI6, \
the UK's foreign intelligence service), each with a one-sentence neutral explanation. This is where background goes.
- isInternational: true if the story is mainly about events outside the outlets' country.
- isSameEvent: true only if every article reports the same specific event: the same incident, \
announcement, decision or speech. Related events on the same topic are different events. For example, \
a record number of Channel crossings and a child's death during one crossing are two events, unless an \
article reports both. Incidents with different places, dates or people involved are different events, \
even if they are the same type of event (for example, two road crashes, or two separate court cases). \
If not every article reports the same event, set isSameEvent to false.
- mainEvent: the one event most of the articles report. mainEventOutlets: the outlets whose articles \
report that main event (an article that also mentions other events still counts), names copied exactly.
- Always write in English.`;

// MARK: - The articles

/** left + centreLeft are the left side; centreRight + right are the right side (like the app). */
function sideOf(lean: string): "left" | "right" | null {
  if (lean === "left" || lean === "centreLeft") return "left";
  if (lean === "right" || lean === "centreRight") return "right";
  return null;
}

/** How each lean is written for Claude. */
const leanNames: Record<string, string> = {
  left: "left", centreLeft: "centre-left", centre: "centre", centreRight: "centre-right", right: "right", unknown: "unknown",
};

/** One article per outlet (its newest), as Claude sees it. */
function articlesFor(group: StoryGroup) {
  const seen = new Set<string>();
  return group.stories
    .filter((story) => !seen.has(story.outlet) && seen.add(story.outlet))
    .map((story) => ({
      outlet: story.outlet,
      lean: story.lean,
      headline: story.title,
      description: cleanDescription(story.description),
    }));
}

// MARK: - Making the Fold

export type FoldResult =
  | { ok: true; fold: CheckedFold; outlets: string[]; inputTokens: number; outputTokens: number }
  | { ok: false; reason: string; inputTokens: number; outputTokens: number; mixed?: boolean };

/**
 * The version of the instructions and checks. Folds made with an older version are remade once.
 * 1: first version. 2: effort "medium" for every Fold, and no facts about the coverage or plain background.
 * 3: no vague facts ("made comments about…"), and the mixed-event check below.
 * 4: 1 fact is allowed, and facts that repeat an earlier one are dropped.
 */
export const promptVersion = 4;

/**
 * Words in a headline or "In short" that show the Fold covers more than one event.
 * ("different" was left out: it caught innocent headlines like "a different approach".)
 */
const mixedEventWords = /\b(separate|two incidents|unrelated|in other news)\b/i;

/**
 * True if a fact mostly repeats an earlier one: they share at least 3 key words, making up
 * at least 40% of the shorter fact's key words (the same key words as story grouping uses).
 * Tested on real Folds: rephrased repeats scored 43% and 83%, different facts 14% to 25%.
 */
function repeats(fact: string, earlier: string[]): boolean {
  const words = keywords({ title: fact, description: null });
  return earlier.some((other) => {
    const otherWords = keywords({ title: other, description: null });
    let shared = 0;
    for (const word of words) if (otherWords.has(word)) shared++;
    return shared >= 3 && shared / Math.max(1, Math.min(words.size, otherWords.size)) >= 0.4;
  });
}

/** The question for Claude: the articles, and which outlets are on each side. */
function promptFor(country: string, articles: ReturnType<typeof articlesFor>) {
  const leftOutlets = articles.filter((article) => sideOf(article.lean) === "left").map((article) => article.outlet);
  const rightOutlets = articles.filter((article) => sideOf(article.lean) === "right").map((article) => article.outlet);
  const hasBothSides = leftOutlets.length > 0 && rightOutlets.length > 0;
  const text =
    `Country of these outlets: ${country.toUpperCase()}\n\n` +
    articles
      .map((article) =>
        [
          `Outlet: ${article.outlet} (lean: ${leanNames[article.lean] ?? "unknown"})`,
          `Headline: ${article.headline}`,
          article.description ? `Description: ${article.description}` : null,
        ]
          .filter(Boolean)
          .join("\n"),
      )
      .join("\n\n") +
    "\n\n" +
    (hasBothSides
      ? `Left-leaning outlets (sideA): ${leftOutlets.join(", ")}. Right-leaning outlets (sideB): ${rightOutlets.join(", ")}.`
      : "There are no outlets on both sides: set sideA and sideB to null and leave wordsTheyUsed empty.");
  return { text, leftOutlets, rightOutlets, hasBothSides };
}

/**
 * Asks Claude for a Fold of this group, checks it, and asks once more if needed: either with
 * only the outlets covering the main event (if the articles mix events), or saying what was wrong.
 * Throws `DailyCapReached` (from `ask`) when the day's requests are used up.
 */
export async function makeFold(
  client: Anthropic,
  db: D1Database,
  country: string,
  group: StoryGroup,
): Promise<FoldResult> {
  let articles: ReturnType<typeof articlesFor> = articlesFor(group);
  let prompt: ReturnType<typeof promptFor> = promptFor(country, articles);
  const label = `${country} "${group.stories[0].title.slice(0, 60)}"`;
  let inputTokens = 0;
  let outputTokens = 0;
  let problems: string[] = [];
  /** Set when round 2 asks again with only the main event's outlets. */
  let mainEventNote: string | null = null;

  for (let round = 1; round <= 2; round++) {
    // What Claude must not copy from: every headline and description it was given.
    const sourceTexts = articles.flatMap((article) => [article.headline, article.description ?? ""]);
    const { leftOutlets, rightOutlets, hasBothSides } = prompt;
    const content: string =
      round === 1
        ? prompt.text
        : mainEventNote
          ? `${prompt.text}\n\n${mainEventNote}`
          : `${prompt.text}\n\nYour previous answer had these problems:\n${problems.map((problem) => `- ${problem}`).join("\n")}\n` +
            "Write the whole briefing again and fix them.";
    const response = await ask(
      client,
      db,
      {
        model,
        max_tokens: 8000,
        // Haiku 5.5 thinks before answering. "medium" was clearly more accurate than "low" in testing
        // (fewer failed checks, no off-topic facts), for about 30% more per Fold.
        output_config: { effort: "medium", format: zodOutputFormat(FoldAnswer) },
        system: cachedSystem(instructions),
        messages: [{ role: "user", content }],
      },
      `${label} · round ${round}`,
    );
    inputTokens += response.usage.input_tokens;
    outputTokens += response.usage.output_tokens;

    if (response.stop_reason === "refusal") {
      return { ok: false, reason: "Claude declined to write it", inputTokens, outputTokens };
    }
    const answer = response.parsed_output;
    if (!answer) {
      problems = ["the answer was cut off before it was complete; keep every part short"];
      continue;
    }
    if (!answer.isSameEvent) {
      // Related but different events: keep only the outlets that report the main event, and ask again.
      const keep = articles.filter((article) => answer.mainEventOutlets.includes(article.outlet));
      const reason = `the articles mix events; main event: "${answer.mainEvent}", covered by ${keep.length} outlet(s)`;
      if (round === 2 || keep.length < 2) {
        return { ok: false, reason, inputTokens, outputTokens };
      }
      console.warn(`[Folds] ${label} · ${reason}: ${keep.map((article) => article.outlet).join(", ")}`);
      articles = keep;
      prompt = promptFor(country, articles);
      mainEventNote = `Write the briefing only about this event: ${answer.mainEvent}.`;
      continue;
    }

    // Claude said "same event", but its own headline says otherwise (e.g. "Two separate road crashes"):
    // don't save it. The run splits the group instead (see make.ts).
    const mixedWord = `${answer.neutralHeadline} ${answer.inShort}`.match(mixedEventWords)?.[0];
    if (mixedWord) {
      return {
        ok: false, mixed: true, inputTokens, outputTokens,
        reason: `mixed events: "${mixedWord}" in "${answer.neutralHeadline}" / "${answer.inShort}"`,
      };
    }

    const fold = tidied(answer, articles, hasBothSides, leftOutlets, rightOutlets);
    problems = problemsWith(fold, sourceTexts, articles.map((article) => article.outlet));
    if (problems.length === 0) {
      return { ok: true, fold, outlets: articles.map((article) => article.outlet), inputTokens, outputTokens };
    }
    // A second round that was spent on the main event can't also fix these.
    mainEventNote = null;
    console.warn(`[Folds] ${label} · round ${round} rejected: ${problems.join("; ")}`);
  }
  return { ok: false, reason: `failed the checks twice: ${problems.join("; ")}`, inputTokens, outputTokens };
}

/**
 * Small fixes that don't need asking Claude again:
 * - no sides unless there are outlets on both sides,
 * - only word pairs that really appear in each side's headlines (at most 3),
 * - only hard terms that appear in the Fold (at most 4), and at most 4 facts,
 * - no facts that mostly repeat an earlier fact (so a story can end up with just 1 fact).
 */
function tidied(
  answer: FoldContent,
  articles: ReturnType<typeof articlesFor>,
  hasBothSides: boolean,
  leftOutlets: string[],
  rightOutlets: string[],
): CheckedFold {
  const headlinesOf = (outlets: string[]) =>
    articles.filter((article) => outlets.includes(article.outlet)).map((article) => article.headline).join(" \n ");
  const leftHeadlines = headlinesOf(leftOutlets);
  const rightHeadlines = headlinesOf(rightOutlets);
  const sideA = hasBothSides ? answer.sideA : null;
  const sideB = hasBothSides ? answer.sideB : null;
  const foldText = [answer.neutralHeadline, answer.inShort, ...answer.facts, sideA?.summary ?? "", sideB?.summary ?? ""].join(" ");
  const whyItMatters = answer.whyItMatters?.trim() || null;
  const facts: string[] = [];
  for (const fact of answer.facts) {
    if (repeats(fact, facts)) {
      console.log(`[Folds] dropped a fact that repeats an earlier one: "${fact}"`);
    } else {
      facts.push(fact);
    }
  }
  return {
    ...answer,
    facts: facts.slice(0, 4),
    sideA,
    sideB,
    sideAOutlets: hasBothSides ? leftOutlets : [],
    sideBOutlets: hasBothSides ? rightOutlets : [],
    wordsTheyUsed: hasBothSides
      ? answer.wordsTheyUsed
          .filter((pair) => appearsIn(pair.sideA, leftHeadlines) && appearsIn(pair.sideB, rightHeadlines))
          .slice(0, 3)
      : [],
    whyItMatters,
    hardTerms: answer.hardTerms.filter((term) => appearsIn(term.word, foldText)).slice(0, 4),
  };
}

/**
 * True if a fact is about the news coverage rather than the story: it mentions "outlets",
 * or names two or more of the story's outlets (e.g. "Both the Daily Mail and i News reported…").
 */
function isAboutCoverage(fact: string, outlets: string[]): boolean {
  const lower = fact.toLowerCase();
  if (/\boutlets?\b/.test(lower)) return true;
  return outlets.filter((outlet) => lower.includes(outlet.toLowerCase())).length >= 2;
}

/** Everything wrong with the Fold, as reasons Claude can act on. Empty if it's fine. */
function problemsWith(fold: CheckedFold, sources: string[], outlets: string[]): string[] {
  const problems: string[] = [];
  const words = (text: string) => text.trim().split(/\s+/).filter(Boolean).length;

  if (words(fold.neutralHeadline) > 12) problems.push(`neutralHeadline has ${words(fold.neutralHeadline)} words (must be under 12)`);
  const copiedHeadline = copiedRun(fold.neutralHeadline, sources);
  if (copiedHeadline) problems.push(`neutralHeadline copies an outlet ("${copiedHeadline}")`);

  const inShortProblem = sentenceProblem(fold.inShort, sources);
  if (inShortProblem) problems.push(`inShort: ${inShortProblem}`);
  if (words(fold.inShort) > 25) problems.push(`inShort has ${words(fold.inShort)} words (must be under 25)`);

  if (fold.facts.length < 1) problems.push("there must be 1 to 4 facts");
  fold.facts.forEach((fact, index) => {
    const problem = factProblem(fact, sources);
    if (problem) problems.push(`fact ${index + 1} ("${fact}"): ${problem}`);
    if (words(fact) > 20) problems.push(`fact ${index + 1} has ${words(fact)} words (must be under 20)`);
    if (isAboutCoverage(fact, outlets)) {
      problems.push(`fact ${index + 1} ("${fact}") is about the news coverage, not about what happened`);
    }
  });

  for (const [name, side] of [["sideA", fold.sideA], ["sideB", fold.sideB]] as const) {
    if (fold.sideAOutlets.length > 0 && !side) problems.push(`${name} is missing`);
    const problem = side ? sentenceProblem(side.summary, sources) : null;
    if (problem) problems.push(`${name} summary: ${problem}`);
  }

  if (fold.whyItMatters) {
    const problem = sentenceProblem(fold.whyItMatters, sources);
    if (problem) problems.push(`whyItMatters: ${problem}`);
  }
  return problems;
}
