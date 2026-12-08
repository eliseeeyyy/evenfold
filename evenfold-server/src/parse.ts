// Reading RSS and Atom feeds (the two common formats) into simple items, like the app's RSSParser.
import { XMLParser } from "fast-xml-parser";
import { firstPhoto } from "./clean";

/** One story read from a feed, before it's cleaned. */
export interface FeedItem {
  title: string;
  link: string;
  summary: string;
  dateText: string;
  guid: string;
  imageURL: string;
  categories: string[];
}

const parser = new XMLParser({
  ignoreAttributes: false,
  attributeNamePrefix: "@_",
  // These can appear once or many times; always give a list, so the code below is simpler.
  isArray: (name) => ["item", "entry", "category", "link", "media:content", "media:thumbnail", "enclosure"].includes(name),
  // Keep "&amp;" etc. as written; `cleaned()` decodes them the same way for every feed.
  processEntities: false,
  // Don't turn headlines like "2026" into numbers.
  parseTagValue: false,
});

/** The text inside a tag, whether it's plain text or text with attributes ({ "#text": … }). */
function text(value: unknown): string {
  if (value == null) return "";
  if (typeof value === "string") return value.trim();
  if (typeof value === "number") return String(value);
  if (Array.isArray(value)) return text(value[0]);
  if (typeof value === "object" && "#text" in (value as Record<string, unknown>)) {
    return text((value as Record<string, unknown>)["#text"]);
  }
  return "";
}

/** The story's link: RSS has <link>text</link>, Atom has <link href="…"> (preferably rel="alternate"). */
function linkOf(item: Record<string, unknown>): string {
  const links = (item.link as unknown[] | undefined) ?? [];
  for (const link of links) {
    if (typeof link === "string" && link.trim()) return link.trim();
  }
  const withHref = links.filter((link): link is Record<string, string> => typeof link === "object" && link !== null && "@_href" in link);
  const alternate = withHref.find((link) => !link["@_rel"] || link["@_rel"] === "alternate");
  return (alternate ?? withHref[0])?.["@_href"] ?? text(links[0]);
}

/**
 * The biggest picture: feeds can list several sizes of one photo (<media:content>,
 * <media:thumbnail>, <enclosure>). A size that isn't given counts as small for thumbnails and
 * as medium for the others. No picture tag? Many WordPress feeds put the photo in the text instead.
 */
function imageOf(item: Record<string, unknown>, html: string): string {
  let best = "";
  let bestWidth = -1;
  for (const tag of ["enclosure", "media:content", "media:thumbnail"]) {
    for (const entry of (item[tag] as Array<Record<string, string>> | undefined) ?? []) {
      const url = entry?.["@_url"];
      const type = entry?.["@_type"];
      if (!url || (type && !type.startsWith("image"))) continue;
      const width = Number(entry["@_width"]) || (tag === "media:thumbnail" ? 0 : 600);
      if (width > bestWidth) {
        best = url;
        bestWidth = width;
      }
    }
  }
  return best || firstPhoto(html) || "";
}

/** Reads a feed. Throws if the text isn't a feed at all (broken XML or a web page). */
export function readFeed(xml: string): FeedItem[] {
  const document = parser.parse(xml) as Record<string, any>;
  // RSS 2.0: <rss><channel><item>. RSS 1.0 (e.g. DW): <rdf:RDF><item>. Atom: <feed><entry>.
  const items: Record<string, unknown>[] =
    document?.rss?.channel?.item ?? document?.["rdf:RDF"]?.item ?? document?.feed?.entry ?? null;
  if (!items) {
    throw new Error("not a feed (no <item> or <entry> found)");
  }
  return items.map((item) => {
    const description = text(item.description) || text(item.summary);
    const articleHTML = text(item["content:encoded"]) || text(item.content);
    return {
      title: text(item.title),
      link: linkOf(item),
      summary: description || articleHTML,
      dateText: text(item.pubDate) || text(item["dc:date"]) || text(item.published) || text(item.updated),
      guid: text(item.guid) || text(item.id),
      imageURL: imageOf(item, description + articleHTML),
      categories: ((item.category as unknown[] | undefined) ?? [])
        .map((category) => text(category) || (category as Record<string, string>)?.["@_term"] || "")
        .filter(Boolean),
    };
  });
}

/** One article from a Google News sitemap: just its headline, link, publish time and photo. */
export interface SitemapItem {
  title: string;
  link: string;
  dateText: string;
  imageURL: string;
}

/** The text inside the first <tag>…</tag> in `block`, without a CDATA wrapper. */
function tagText(block: string, tag: string): string {
  const match = block.match(new RegExp(`<${tag}[^>]*>\\s*(?:<!\\[CDATA\\[)?([\\s\\S]*?)(?:\\]\\]>)?\\s*</${tag}>`));
  return match?.[1]?.trim() ?? "";
}

/**
 * Reads a Google News sitemap (<urlset> of <url> blocks with <news:title> and <news:publication_date>).
 * Sitemaps can be large (500 articles), and their format is always the same, so they're read with a
 * few simple patterns instead of the full XML reader, which uses much less of the server's time.
 * Throws if it isn't a news sitemap.
 */
export function readSitemap(xml: string): SitemapItem[] {
  if (!xml.includes("<urlset")) throw new Error("not a sitemap (no <urlset> found)");
  const items: SitemapItem[] = [];
  for (const match of xml.matchAll(/<url>([\s\S]*?)<\/url>/g)) {
    const block = match[1]!;
    const title = tagText(block, "news:title");
    // Not a news entry (e.g. a section page): skipped.
    if (!title) continue;
    items.push({ title, link: tagText(block, "loc"), dateText: tagText(block, "news:publication_date"), imageURL: tagText(block, "image:loc") });
  }
  if (items.length === 0) throw new Error("not a news sitemap (no <news:title> found)");
  return items;
}
