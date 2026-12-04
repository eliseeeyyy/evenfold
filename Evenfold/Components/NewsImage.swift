import SwiftUI

/// A news photo that loads from the web and fills the space it's given.
/// While it loads, if it fails, or if there's no photo, a quiet grey box with a newspaper symbol shows instead.
/// Photos are shown in full colour (see `EvenfoldTheme.photosInBlackAndWhite`).
///
/// Big photos ask for the sharpest version the outlet has (see `HighResImage`); if that
/// doesn't load, they fall back to the original address. Small thumbnails (`isThumbnail`) use the
/// outlet's normal photo, so scrolling a list never downloads and shrinks huge images.
struct NewsImage: View {
    let url: URL?
    /// True for small photos, like the square on a story row.
    var isThumbnail = false

    var body: some View {
        let sharpURL = isThumbnail ? url : HighResImage.url(for: url)
        // `Color.clear` decides the size; the photo is drawn on top of it,
        // so the photo can never grow bigger than its box.
        Color.clear
            .overlay {
                AsyncImage(url: sharpURL) { phase in
                    if let image = phase.image {
                        photo(image)
                    } else if phase.error != nil, sharpURL != url {
                        // The bigger version isn't there: use the photo the feed gave.
                        AsyncImage(url: url) { original in
                            if let image = original.image { photo(image) } else { placeholder }
                        }
                    } else {
                        placeholder
                    }
                }
            }
            .clipped()
            // The photo is decoration only, so it never takes taps and VoiceOver skips it.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func photo(_ image: Image) -> some View {
        image
            .resizable()
            .scaledToFill()
            .grayscale(EvenfoldTheme.photosInBlackAndWhite ? 1 : 0)
    }

    /// A quiet grey box with a newspaper symbol (loading, failed, or no photo).
    private var placeholder: some View {
        ZStack {
            EvenfoldTheme.placeholder
            Image(systemName: "newspaper")
                .foregroundStyle(EvenfoldTheme.textTertiary)
        }
    }
}

/// Turns a news photo's address into the address of a bigger, sharper version, for outlets
/// whose feeds link to small thumbnails. Addresses it doesn't recognise are left as they are.
nonisolated enum HighResImage {
    static func url(for url: URL?) -> URL? {
        guard let url else { return nil }
        var address = url.absoluteString

        // BBC: ".../ace/standard/240/..." is 240 pixels wide; 976 is the biggest standard size.
        address = address.replacing(/\/ace\/(standard|ws)\/\d+\//) { match in "/ace/\(match.1)/976/" }
        // The Mirror and other Reach papers: ".../ALTERNATES/s98/..." → 1200 pixels wide.
        address = address.replacing(/\/ALTERNATES\/s\d+\//, with: "/ALTERNATES/s1200/")
        // Phys.org: ".../csz/news/tmb/..." is a 90-pixel thumbnail; "800a" is 800 pixels wide.
        address = address.replacing("/csz/news/tmb/", with: "/csz/news/800a/")
        // WordPress sites add the size to small copies, e.g. "photo-150x150.jpg": use the full photo.
        address = address.replacing(/-\d{2,4}x\d{2,4}(\.(jpe?g|png|webp))/) { match in String(match.1) }

        // Sites that size photos by the address, e.g. The Independent's "photo.jpg?width=120":
        // ask for 1200 pixels instead. Skipped for signed addresses (with "auth=" or "s="),
        // like The Guardian's, which stop working if they're changed.
        if var components = URLComponents(string: address), var items = components.queryItems,
           !items.contains(where: { $0.name == "auth" || $0.name == "s" }),
           let index = items.firstIndex(where: { $0.name == "width" || $0.name == "w" }),
           let width = items[index].value.flatMap(Int.init), width < 1200 {
            items[index].value = "1200"
            // The height would squash the photo, so it's left to the site.
            items.removeAll { $0.name == "height" || $0.name == "h" }
            components.queryItems = items
            address = components.string ?? address
        }

        return URL(string: address) ?? url
    }
}

#Preview("NewsImage") {
    VStack(spacing: EvenfoldTheme.gapLarge) {
        // A real photo.
        NewsImage(url: URL(string: "https://picsum.photos/800/450"))
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(EvenfoldTheme.cardShape)
        // No photo: the grey placeholder.
        NewsImage(url: nil)
            .frame(width: 72, height: 72)
            .clipShape(EvenfoldTheme.innerShape)
    }
    .padding(EvenfoldTheme.screenPadding)
    .frame(maxHeight: .infinity)
    .evenfoldScreen()
}
