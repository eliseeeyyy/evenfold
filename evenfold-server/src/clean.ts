// Cleaning feed items, with the same rules as the iOS app (RSSNewsService.swift and RSSParser.swift).

/** Tags that mean a story is sport. It's kept, but marked "Sport" (the app only shows it under Sports). */
const sportWords = new Set(["sport", "sports", "football", "soccer", "tennis", "cricket", "rugby", "formula 1", "f1"]);

/** Tags that mean an item isn't a news story: podcasts, videos, newsletters, live blogs and lifestyle. */
const nonNewsTags = new Set([
  "podcast", "podcasts", "video", "videos", "newsletter", "newsletters", "live", "liveblog",
  "lifestyle", "life-style", "life & style", "life and style", "travel", "food", "fashion", "horoscopes",
]);

/** Words outlets use for their world-news section, in links ("/world/") or categories ("International"). */
const worldSectionWords = new Set([
  "world", "world-news", "worldnews", "international", "global", "us-news", "us-content",
  "europe", "africa", "asia", "americas", "middle-east", "australia-news",
]);

/** Named HTML codes and what they stand for. */
const namedEntities: Record<string, string> = {
  amp: "&", quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " ", hellip: "…",
  rsquo: "’", lsquo: "‘", ldquo: "“", rdquo: "”", ndash: "–", mdash: "—",
};

/** Turns codes like `&amp;` or `&#8217;` back into normal characters. Used for links too. */
export function decoded(text: string): string {
  return text
    .replace(/&#(\d+);/g, (_, code) => String.fromCodePoint(Number(code)))
    .replace(/&#x([0-9a-f]+);/gi, (_, code) => String.fromCodePoint(parseInt(code, 16)))
    .replace(/&([a-z]+);/gi, (whole, name) => namedEntities[name.toLowerCase()] ?? whole);
}

/** Removes HTML tags and codes like `&amp;`, leaving plain text. */
export function cleaned(text: string): string {
  // Tags are removed both before and after decoding, because some feeds write their HTML
  // as codes (`&lt;p&gt;`), which only become tags once decoded.
  const withoutTags = (value: string) => value.replace(/<[^>]+>/g, " ");
  return withoutTags(decoded(withoutTags(text)))
    // Line breaks and double spaces left behind by removed tags.
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * The words a story is tagged with: its link's folders (".../world/..." gives "world") and its
 * categories ("International"), in lowercase without accents ("Świat" becomes "swiat").
 */
export function tags(link: string, categories: string[]): Set<string> {
  let path = "";
  try {
    path = new URL(link).pathname;
  } catch {
    // A link that isn't a proper web address has no folders.
  }
  const pathWords = path.split("/").filter(Boolean);
  const categoryWords = categories.flatMap((category) => category.split(/[:/]/));
  return new Set(
    [...pathWords, ...categoryWords, ...categories].map((word) =>
      word.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase().trim(),
    ),
  );
}

/** False for podcasts, videos, newsletters, live blogs and lifestyle pieces. */
export function isNewsStory(title: string, storyTags: Set<string>): boolean {
  for (const tag of storyTags) {
    if (nonNewsTags.has(tag)) return false;
  }
  const lower = title.toLowerCase();
  // Live blogs, e.g. "🔴 Live: …", "LIVE updates: …", "… as it happened".
  if (title.includes("🔴") || lower.startsWith("live") || lower.includes("live updates") || lower.includes("as it happened")) {
    return false;
  }
  // Podcasts, videos and newsletters, e.g. "Video: …", "Podcast: …", "Morning briefing newsletter".
  const nonNewsStarts = ["video:", "watch:", "listen:", "podcast:", "in pictures:", "quiz:"];
  if (nonNewsStarts.some((start) => lower.startsWith(start)) || lower.includes("podcast") || lower.includes("newsletter")) {
    return false;
  }
  return true;
}

/** True if the story is tagged as sport. */
export function isSport(storyTags: Set<string>): boolean {
  for (const tag of storyTags) {
    if (sportWords.has(tag)) return true;
  }
  return false;
}

/** True if the story's link or categories point to the outlet's world-news section. */
export function isWorldSection(storyTags: Set<string>): boolean {
  for (const tag of storyTags) {
    if (worldSectionWords.has(tag)) return true;
  }
  return false;
}

/** The headline in lowercase letters and numbers only, to spot the same story posted twice. */
export function titleKey(title: string): string {
  return title.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
}

/** The first real photo in some HTML. Skips logos, icons and "support us" banners. */
export function firstPhoto(html: string): string | undefined {
  for (const match of html.matchAll(/<img[^>]+src="([^"]+)"/g)) {
    const address = match[1];
    const lower = address.toLowerCase();
    const isDecoration = ["logo", "icon", "avatar", "support", "banner", "pixel", "emoji"].some((word) => lower.includes(word));
    if (address.startsWith("http") && !isDecoration) return address;
  }
  return undefined;
}
