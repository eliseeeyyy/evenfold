import SwiftUI

/// A small sheet about one news outlet: name, website, owner, founded year,
/// and its political lean if an independent organisation has rated it.
/// Opened by tapping a source in a Fold.
struct SourceInfoSheet: View {
    /// The source that was tapped (its name and the article link).
    let source: Source

    /// The page to show in Safari: the outlet's website or the article.
    @State private var openPage: WebPage?
    @Environment(\.dismiss) private var dismiss

    /// What `Sources.json` knows about this outlet, if anything.
    private var info: SourceInfo? {
        SourceDirectory.info(for: source.name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                    header

                    if let info {
                        details(info)
                        leanSection(info)
                    } else {
                        Text("There's no information about this outlet yet.")
                            .font(EvenfoldTheme.Fonts.body)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                    }

                    buttons
                }
                .padding(EvenfoldTheme.screenPadding)
            }
            .evenfoldScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
            .fullScreenCover(item: $openPage) { page in
                SafariView(url: page.url)
                    .ignoresSafeArea()
            }
        }
        // A small sheet that can be pulled up if the text is large.
        .presentationDetents([.medium, .large])
    }

    // MARK: - Parts

    /// Outlet name and website address.
    private var header: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Text(info?.name ?? source.name)
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            if let host = (info?.website ?? source.url).host() {
                Text(host.replacing("www.", with: ""))
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }
        }
    }

    /// Owner/publisher and founded year, when known.
    private func details(_ info: SourceInfo) -> some View {
        CardGroup {
            detailRow("Owner / publisher", value: info.owner)
            detailRow("Founded", value: info.founded.map { String($0) })
        }
    }

    /// One labelled row, e.g. "Founded   1821". Shows "Not known yet" when empty.
    private func detailRow(_ title: LocalizedStringKey, value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Spacer(minLength: EvenfoldTheme.gapMedium)
            Text(value ?? String(localized: "Not known yet"))
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .multilineTextAlignment(.trailing)
        }
        .font(EvenfoldTheme.Fonts.body)
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    /// The lean scale with "Rating from …", or a note that there's no rating yet.
    private func leanSection(_ info: SourceInfo) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Political lean")

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                if info.hasRating {
                    LeanScale(lean: info.lean)

                    // "Rating from AllSides", linking to their page if there's a link.
                    if let url = info.leanURL {
                        Button {
                            openPage = WebPage(url: url)
                        } label: {
                            Label("Rating from \(info.leanSource)", systemImage: "arrow.up.right")
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                        }
                    } else {
                        Text("Rating from \(info.leanSource)")
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                    }
                } else {
                    Text("No independent rating available yet")
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }
            }
            .evenfoldCard()
        }
    }

    /// "Open Website", plus "Read the Article" so the article is still one tap away.
    private var buttons: some View {
        VStack(spacing: EvenfoldTheme.gapSmall) {
            if let website = info?.website {
                Button {
                    openPage = WebPage(url: website)
                } label: {
                    Label("Open Website", systemImage: "safari")
                }
                .buttonStyle(.evenfoldPrimary)
            }

            Button {
                openPage = WebPage(url: source.url)
            } label: {
                Label("Read the Article", systemImage: "doc.text")
                    .font(EvenfoldTheme.Fonts.button)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)
        }
    }
}

/// A web page to open in Safari. (Needed because a sheet needs something `Identifiable`.)
private struct WebPage: Identifiable {
    let url: URL
    var id: URL { url }
}

// MARK: - Lean scale

/// Five steps from Left to Right, with a white marker on the rated step.
/// Greys only, so no side looks "good" or "bad".
struct LeanScale: View {
    let lean: Lean

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapSmall) {
            // The bar: five equal steps, with a round marker on this outlet's step.
            HStack(spacing: EvenfoldTheme.gapTiny) {
                ForEach(Lean.scale, id: \.self) { step in
                    Capsule()
                        .fill(EvenfoldTheme.cardInner)
                        .frame(height: 6)
                        .overlay {
                            if step == lean {
                                Circle()
                                    .fill(EvenfoldTheme.textPrimary)
                                    .frame(width: 16, height: 16)
                            }
                        }
                }
            }
            .frame(height: 16)

            // Labels under the two ends and the rated step.
            HStack {
                Text(Lean.left.title)
                Spacer()
                Text(lean.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                Spacer()
                Text(Lean.right.title)
            }
            .font(EvenfoldTheme.Fonts.meta)
            .foregroundStyle(EvenfoldTheme.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Political lean: \(lean.title), on a scale from Left to Right")
    }
}

/// One small dot next to a source name in a Fold: ● left side, ◐ centre, ○ right side,
/// so outlets from each side are easy to compare. Shows nothing if the outlet has no independent rating.
struct LeanSideDot: View {
    let sourceName: String

    var body: some View {
        if let info = SourceDirectory.info(for: sourceName), info.hasRating, let symbol = symbol(for: info.lean) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .accessibilityLabel("Rated \(info.lean.title) by \(info.leanSource)")
        }
    }

    private func symbol(for lean: Lean) -> String? {
        switch lean {
        case .left, .centreLeft: "circle.fill"
        case .centre: "circle.lefthalf.filled"
        case .centreRight, .right: "circle"
        case .unknown: nil
        }
    }
}

#Preview("Source info") {
    SourceInfoSheet(source: Source(name: "The Guardian", url: URL(string: "https://www.theguardian.com")!))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Lean scale") {
    // How a rated outlet's scale looks (sample value, not a real rating).
    LeanScale(lean: .centreLeft)
        .evenfoldCard()
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
}
