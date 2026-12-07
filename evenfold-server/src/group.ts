// Grouping stories about the same event, like the app (StoryGrouper.swift).
//
// Two stories are the same event only if BOTH:
// - they share at least 2 key words (common news words left out), and
// - their headlines mean nearly the same thing: the "meaning similarity" of their embeddings
//   (numbers from Workers AI's bge-small model, see embed.ts) is at least 0.75.
// Key words alone put related but different events together (e.g. a record day of Channel
// crossings and a girl's death during a crossing share up to 10 key words), and meaning alone
// puts different events on the same topic together (two different AI stories score 0.82).
// The 0.75 was tuned on a day of UK headlines: those two Channel stories score about 0.69,
// while different outlets' headlines about one event mostly score 0.78 to 0.85.
//
// If Workers AI isn't available, it falls back to the app's stricter key-word-only rule.

/** One saved story, as read from the database for grouping. */
export interface GroupStory {
  id: string;
  outlet: string;
  lean: string;
  kind: string;
  title: string;
  description: string | null;
  link: string;
  publishedAt: number;
  /** The headline's embedding (384 numbers), or `null` if Workers AI couldn't make one. */
  embedding: number[] | null;
}

/** What "same event" needs: shared key words AND meaning similarity. */
interface Rule {
  minimumSharedWords: number;
  minimumSimilarity: number;
}
/** The normal rule. */
const normalRule: Rule = { minimumSharedWords: 2, minimumSimilarity: 0.75 };
/**
 * The stricter rule for splitting a group that turned out to mix events (see `splitGroup`):
 * only headlines that are very close in meaning stay together.
 */
const splitRule: Rule = { minimumSharedWords: 3, minimumSimilarity: 0.85 };

/** Stories about the same event. The first story is the one the others were matched against. */
export interface StoryGroup {
  stories: GroupStory[];
  /** Each outlet once, in the order they joined. */
  outlets: string[];
  /** The newest story's date. */
  latestAt: number;
}

/**
 * Common words in English news that don't say what a story is about, so they never count as
 * shared key words. A copy of `StoryGrouper.commonWords` in the app: keep the two the same.
 */
const commonWords = new Set([
  // Everyday words
  "with", "from", "that", "this", "will", "after", "over", "about", "into", "than", "more", "what",
  "when", "where", "which", "their", "they", "have", "been", "were", "your", "could", "would", "should",
  "being", "amid", "there", "here", "also", "them", "these", "those", "some", "many", "most", "other",
  "only", "still", "back", "down", "while", "before", "because", "between", "under", "against", "during",
  "without", "since", "every", "around", "just", "even", "like", "make", "made", "takes", "take", "come",
  "comes", "goes", "gets", "give", "given", "need", "needs", "want", "wants", "much", "very", "first",
  // Saying, announcing and warning
  "says", "said", "say", "told", "tells", "announce", "announced", "announces", "announcement",
  "unveil", "unveiled", "unveils", "unveiling", "warn", "warns", "warned", "warning", "call", "calls",
  "called", "claim", "claims", "claimed", "reveal", "reveals", "revealed", "urge", "urges", "urged",
  "vows", "vowed", "admits", "insists", "confirms", "confirmed", "slams", "hits", "faces",
  // Plans and changes
  "plan", "plans", "planned", "reform", "reforms", "change", "changes", "move", "moves", "deal",
  "deals", "bill", "rules", "scheme", "proposal", "proposals", "review", "major", "huge", "biggest",
  // Who: government and officials
  "government", "minister", "ministers", "secretary", "official", "officials", "spokesperson",
  "leader", "leaders", "chief", "head", "president", "office", "department", "council", "people",
  "public", "national", "state",
  // News words
  "news", "live", "update", "updates", "latest", "report", "reports", "reported", "breaking",
  "exclusive", "analysis", "opinion", "watch", "video", "explained", "everything", "know",
  // Time
  "year", "years", "week", "weeks", "month", "months", "today", "yesterday", "tomorrow", "weekend",
  "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
  // Places too common in this app's news to tell stories apart
  "britain", "british", "england", "english", "world", "global", "europe", "european", "country",
  // Words that used to cause false matches
  "league", "premier", "championship", "finals", "police", "woman", "girls", "family",
]);

/**
 * The key words of a story's headline and description: lowercase, at least 4 letters,
 * no common news words, and only the first 5 letters (so "pension" and "pensions" match).
 */
export function keywords(story: { title: string; description: string | null }): Set<string> {
  const text = `${story.title} ${story.description ?? ""}`;
  const words = text
    .split(/[^\p{L}\p{N}]+/u)
    .map((word) => word.toLowerCase())
    .filter((word) => [...word].length >= 4 && !commonWords.has(word))
    .map((word) => [...word].slice(0, 5).join(""));
  return new Set(words);
}

/** How alike two embeddings are in meaning (cosine similarity): 1 is identical, around 0.5 is unrelated. */
export function similarity(a: number[], b: number[]): number {
  let dot = 0;
  let lengthA = 0;
  let lengthB = 0;
  for (let index = 0; index < a.length; index++) {
    dot += a[index] * b[index];
    lengthA += a[index] * a[index];
    lengthB += b[index] * b[index];
  }
  return dot / Math.sqrt(lengthA * lengthB || 1);
}

/** How many key words two stories share. */
function sharedWords(first: Set<string>, second: Set<string>): number {
  let shared = 0;
  for (const word of first) if (second.has(word)) shared++;
  return shared;
}

/** Same event: at least 2 shared key words AND similar meaning, or the key-word-only rule without embeddings. */
function isSameEvent(
  first: { words: Set<string>; embedding: number[] | null },
  second: { words: Set<string>; embedding: number[] | null },
  rule: Rule,
): boolean {
  if (!first.embedding || !second.embedding) return isSameStory(first.words, second.words);
  return (
    sharedWords(first.words, second.words) >= rule.minimumSharedWords &&
    similarity(first.embedding, second.embedding) >= rule.minimumSimilarity
  );
}

/**
 * The app's rule for "same story" without word meanings (`StoryGrouper.isSameStory`):
 * - at least 5 shared key words that make up at least 30% of the shorter list, or
 * - at least 3 shared key words that make up at least half of the shorter list.
 */
export function isSameStory(first: Set<string>, second: Set<string>): boolean {
  const shared = sharedWords(first, second);
  const share = shared / Math.max(1, Math.min(first.size, second.size));
  return (shared >= 5 && share >= 0.3) || (shared >= 3 && share >= 0.5);
}

/**
 * Puts the stories into groups. Like the app, each story is compared with one story (the
 * group's first), not with every member, so a group can't drift from one event to another.
 * Stories are taken newest first, so each group starts from its newest headline.
 */
export function groupStories(stories: GroupStory[], rule: Rule = normalRule): StoryGroup[] {
  const sorted = [...stories].sort((a, b) => b.publishedAt - a.publishedAt);
  const groups: Array<{ seed: { words: Set<string>; embedding: number[] | null }; stories: GroupStory[] }> = [];
  for (const story of sorted) {
    const candidate = { words: keywords(story), embedding: story.embedding };
    const group = groups.find((existing) => isSameEvent(existing.seed, candidate, rule));
    if (group) {
      group.stories.push(story);
    } else {
      groups.push({ seed: candidate, stories: [story] });
    }
  }
  return groups.map(({ stories: members }) => ({
    stories: members,
    outlets: [...new Set(members.map((story) => story.outlet))],
    latestAt: Math.max(...members.map((story) => story.publishedAt)),
  }));
}

/**
 * The top groups for a country: most outlets first, then the newest. A group needs:
 * - at least 2 different outlets (one outlet's story has nothing to compare), and
 * - at least one story from a feed used for headlines ("home" or "mixed"),
 *   so a group made only of search-only feeds (often world news) isn't folded.
 */
export function topGroups(groups: StoryGroup[], limit: number): StoryGroup[] {
  return groups
    .filter((group) => group.outlets.length >= 2 && group.stories.some((story) => story.kind !== "searchOnly"))
    .sort((a, b) => b.outlets.length - a.outlets.length || b.latestAt - a.latestAt)
    .slice(0, limit);
}

/**
 * Splits a group that turned out to mix events (e.g. two different road crashes) with the stricter
 * rule. Returns the parts with at least 2 outlets, or an empty list if it doesn't split.
 */
export function splitGroup(group: StoryGroup): StoryGroup[] {
  const parts = groupStories(group.stories, splitRule);
  if (parts.length < 2) return [];
  return parts.filter((part) => part.outlets.length >= 2);
}

/** One article per outlet (its newest), as saved with the Fold and shown in the app's Sources. Only `outlets`, if given. */
export function sourcesOf(group: StoryGroup, outlets?: string[]) {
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
