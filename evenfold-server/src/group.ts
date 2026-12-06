// Grouping stories about the same event, with the app's key-word rule (StoryGrouper.swift).
//
// The app also compares meaning with Apple's on-device word embeddings. The server has no
// such model, so it uses only the app's key-word rule, which is the app's own fallback for
// phones without embeddings. It's stricter: it misses some differently-worded coverage,
// but rarely puts two different stories together.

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
}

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

/**
 * The app's rule for "same story" without word meanings (`StoryGrouper.isSameStory`):
 * - at least 5 shared key words that make up at least 30% of the shorter list, or
 * - at least 3 shared key words that make up at least half of the shorter list.
 */
export function isSameStory(first: Set<string>, second: Set<string>): boolean {
  let shared = 0;
  for (const word of first) if (second.has(word)) shared++;
  const share = shared / Math.max(1, Math.min(first.size, second.size));
  return (shared >= 5 && share >= 0.3) || (shared >= 3 && share >= 0.5);
}

/**
 * Puts the stories into groups. Like the app, each story is compared with one story (the
 * group's first), not with every member, so a group can't drift from one event to another.
 * Stories are taken newest first, so each group starts from its newest headline.
 */
export function groupStories(stories: GroupStory[]): StoryGroup[] {
  const sorted = [...stories].sort((a, b) => b.publishedAt - a.publishedAt);
  const groups: Array<{ seedWords: Set<string>; stories: GroupStory[] }> = [];
  for (const story of sorted) {
    const words = keywords(story);
    const group = groups.find((candidate) => isSameStory(candidate.seedWords, words));
    if (group) {
      group.stories.push(story);
    } else {
      groups.push({ seedWords: words, stories: [story] });
    }
  }
  return groups.map(({ stories: members }) => ({
    stories: members,
    outlets: [...new Set(members.map((story) => story.outlet))],
    latestAt: Math.max(...members.map((story) => story.publishedAt)),
  }));
}

/**
 * The top groups for a country: most outlets first, then the newest.
 * A group needs at least one story from a feed used for headlines ("home" or "mixed"),
 * so a group made only of search-only feeds (often world news) isn't folded.
 */
export function topGroups(groups: StoryGroup[], limit: number): StoryGroup[] {
  return groups
    .filter((group) => group.stories.some((story) => story.kind !== "searchOnly"))
    .sort((a, b) => b.outlets.length - a.outlets.length || b.latestAt - a.latestAt)
    .slice(0, limit);
}
