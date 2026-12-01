import Foundation

/// One story read from an RSS or Atom feed, before it becomes an `Article`.
nonisolated struct RSSItem: Sendable {
    var title = ""
    var link = ""
    var summary = ""
    var dateText = ""
    var guid = ""
    var imageURL = ""
    var categories: [String] = []
}

/// Reads RSS and Atom news feeds (the two common formats) using Apple's `XMLParser`.
///
/// A feed is a list of `<item>` (RSS) or `<entry>` (Atom) blocks, each with a title,
/// link, short description and date. The parser walks through the XML tag by tag
/// and fills in one `RSSItem` per block.
///
/// `nonisolated` so it can run in the background, away from the main thread.
nonisolated final class RSSParser: NSObject, XMLParserDelegate {

    private var items: [RSSItem] = []
    /// The item being read right now, or `nil` when we're outside an item.
    private var current: RSSItem?
    /// The text inside the tag being read right now.
    private var text = ""
    /// How wide the current item's chosen picture is (0 if unknown), so the biggest one is kept.
    private var imageWidth = -1
    /// The current item's full article HTML, if the feed has it (only used to find a photo).
    private var articleHTML = ""

    /// Turns feed data into items. Returns an empty list if the data isn't a valid feed.
    static func items(from data: Data) -> [RSSItem] {
        read(data).items
    }

    /// Turns feed data into items, and says if the XML was broken.
    /// A broken feed can still give a few items (everything before the mistake).
    static func read(_ data: Data) -> (items: [RSSItem], isBroken: Bool) {
        let delegate = RSSParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        let finished = parser.parse()
        return (delegate.items, !finished)
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = elementName.lowercased()
        text = ""

        if name == "item" || name == "entry" {
            current = RSSItem()
            imageWidth = -1
            articleHTML = ""
            return
        }
        guard current != nil else { return }

        // Atom puts the link in an attribute: <link href="…"/>
        if name == "link", let href = attributes["href"], current?.link.isEmpty == true {
            current?.link = href
        }
        // Pictures come as <enclosure url="…"> or <media:content url="…"> / <media:thumbnail url="…">.
        // A feed can list several sizes of one photo: keep the widest. A size that isn't given
        // counts as small for thumbnails and as medium for the others.
        if name == "enclosure" || name == "media:content" || name == "media:thumbnail",
           let url = attributes["url"], !url.isEmpty,
           attributes["type"].map({ $0.hasPrefix("image") }) ?? true {
            let width = attributes["width"].flatMap(Int.init) ?? (name == "media:thumbnail" ? 0 : 600)
            if width > imageWidth {
                current?.imageURL = url
                imageWidth = width
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        // Some feeds wrap text in <![CDATA[ … ]]>.
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if name == "item" || name == "entry" {
            if var current {
                // No picture tag? Many WordPress feeds put the photo inside the description instead.
                if current.imageURL.isEmpty, let photo = Self.firstPhoto(in: current.summary + articleHTML) {
                    current.imageURL = photo
                }
                items.append(current)
            }
            current = nil
            return
        }
        guard current != nil else { return }

        switch name {
        case "title":
            current?.title = value
        case "link" where !value.isEmpty && current?.link.isEmpty == true:
            current?.link = value
        case "content:encoded":
            // The full article: used if there's no description yet, and to find a photo.
            articleHTML = value
            if current?.summary.isEmpty == true { current?.summary = value }
        case "description", "summary":
            // Keep the first one: the short description, not the full article text.
            if current?.summary.isEmpty == true { current?.summary = value }
        case "pubdate", "updated", "published", "dc:date":
            if current?.dateText.isEmpty == true { current?.dateText = value }
        case "guid", "id":
            current?.guid = value
        case "category":
            if !value.isEmpty { current?.categories.append(value) }
        default:
            break
        }
    }

    // MARK: - Photos inside the description

    /// The first real photo in some HTML, e.g. `<img src="https://…/photo.jpg">`.
    /// Skips logos, icons and "support us" banners, which aren't about the story.
    private static func firstPhoto(in html: String) -> String? {
        for match in html.matches(of: /<img[^>]+src="([^"]+)"/) {
            let address = String(match.1)
            let lower = address.lowercased()
            let isDecoration = ["logo", "icon", "avatar", "support", "banner", "pixel", "emoji"].contains { lower.contains($0) }
            if address.hasPrefix("http"), !isDecoration {
                return address
            }
        }
        return nil
    }
}
