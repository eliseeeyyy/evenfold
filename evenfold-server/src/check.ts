// Checking what Claude wrote, with the same rules as the app's FactChecker.swift.
//
// One difference: the app also asks Apple's language tagger whether a fact has a verb.
// The server has no such tagger, so that one rule is left out here. The other rules
// (lowercase start, dashes, too short, cut off, loaded words, copying) are the same.
import { cleaned } from "./clean";

/** The most words a description may have before it's shortened (at a full sentence). */
const maxDescriptionWords = 45;

/**
 * True if the text stops part-way: "…", "...", or no full stop, question mark,
 * exclamation mark or closing quote at the end.
 */
export function looksCutOff(text: string): boolean {
  const trimmed = text.trim();
  if (trimmed.endsWith("…") || trimmed.endsWith("...")) return true;
  const last = trimmed.at(-1);
  return last === undefined || !`.!?"”’')`.includes(last);
}

/**
 * A description ready for Claude: no HTML, shortened at a full sentence if it's long.
 * `null` if it's empty or cut off, so Claude never sees (or copies) a fragment.
 */
export function cleanDescription(text: string | null): string | null {
  if (!text) return null;
  let clean = cleaned(text);
  if (!clean || looksCutOff(clean)) return null;
  const words = clean.split(" ");
  if (words.length > maxDescriptionWords) {
    const start = words.slice(0, maxDescriptionWords).join(" ");
    const lastStop = Math.max(start.lastIndexOf("."), start.lastIndexOf("!"), start.lastIndexOf("?"));
    if (lastStop < 0) return null;
    clean = start.slice(0, lastStop + 1);
  }
  return clean;
}

/** Opinion, prediction and loaded words that don't belong in a neutral fact (the app's list). */
const bannedPhrases = [
  "would be", "should", "better if", "could be", "might be", "ought to",
  "slammed", "slams", "firmly", "slumped", "slumps", "blasted", "blasts", "lashed out",
  "furious", "outrage", "shocking", "disaster", "chaos", "humiliating", "brutal", "astonishing",
];

/** Lowercase words without punctuation, so "Reform," and "reform" count as the same word. */
function simpleWords(text: string): string[] {
  return text.toLowerCase().split(/[^\p{L}\p{N}']+/u).filter(Boolean);
}

/** The first run of 8 or more words in a row that also appears in one of the sources, or `null`. */
export function copiedRun(text: string, sources: string[]): string | null {
  const words = simpleWords(text);
  if (words.length < 8) return null;
  const sourceTexts = sources.map((source) => ` ${simpleWords(source).join(" ")} `);
  for (let start = 0; start + 8 <= words.length; start++) {
    const run = words.slice(start, start + 8).join(" ");
    if (sourceTexts.some((source) => source.includes(` ${run} `))) return run;
  }
  return null;
}

/** What's wrong with a sentence Claude wrote (not a fact): cut off, or copied. `null` if fine. */
export function sentenceProblem(text: string, sources: string[]): string | null {
  const trimmed = text.trim();
  if (!trimmed) return "it's empty";
  if (looksCutOff(trimmed)) return "it looks cut off (no full stop at the end)";
  const copied = copiedRun(trimmed, sources);
  if (copied) return `it copies 8 or more words in a row from an article ("${copied}")`;
  return null;
}

/** Words that say someone talked, without saying what: "commented", "made comments", "spoke about"… */
const vagueSpeech = /\b(commented|comments? (on|about)|made (a )?comments?|spoke (about|on)|talked about|responded to|reacted to|weighed in)\b/i;
/** Signs a fact does say what: "said that…", "saying…", "by announcing…", a quote, a colon, or a number. */
const specificSign = /\b(that|saying|said|says|called for|announced|announcing)\b|\bby \w+ing\b|[:"“”‘’]|\d/;

/**
 * True if the fact only says someone talked about something without saying what,
 * e.g. "Reynolds made comments about warnings on AI." (but not "Reynolds said that…").
 */
export function isVague(fact: string): boolean {
  return vagueSpeech.test(fact) && !specificSign.test(fact.replace(vagueSpeech, ""));
}

/** What's wrong with one fact, or `null` if it's fine. */
export function factProblem(fact: string, sources: string[]): string | null {
  const trimmed = fact.trim();
  const first = trimmed.at(0);
  if (first === undefined) return "it's empty";
  if (first !== first.toUpperCase() || "-–—•".includes(first)) {
    return "it starts with a lowercase letter or a dash, so it isn't a complete sentence";
  }
  if (trimmed.split(/\s+/).length < 5) return "it's under 5 words";
  if (looksCutOff(trimmed)) return "it looks cut off (no full stop at the end)";
  const lower = trimmed.toLowerCase();
  const phrase = bannedPhrases.find((banned) => new RegExp(`\\b${banned}\\b`).test(lower));
  if (phrase) return `it uses an opinion or loaded phrase ("${phrase}")`;
  if (isVague(trimmed)) {
    return "it only says someone commented or spoke about something without saying what they said or did";
  }
  const copied = copiedRun(trimmed, sources);
  if (copied) return `it copies 8 or more words in a row from an article ("${copied}")`;
  return null;
}

/** True if the words appear in the text, ignoring capitals (e.g. a word pair in the headlines). */
export function appearsIn(words: string, text: string): boolean {
  const needle = words.trim().toLowerCase();
  return needle.length > 0 && text.toLowerCase().includes(needle);
}
