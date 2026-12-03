import SwiftUI

/// Every article a Fold was built from, opened from the small "4 sources →" link.
/// Each row shows the outlet's name, its lean, its own headline and a link to the article.
struct SourcesSheet: View {
    let sources: [Source]

    /// The article the person chose to read. Setting it opens it in Safari (Reader mode when possible).
    @State private var openArticle: Source?
    /// The outlet chosen with "About this outlet". Setting it opens the source info sheet.
    @State private var infoSource: Source?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                CardGroup {
                    ForEach(sources) { source in
                        row(source)
                    }
                }
                .padding(EvenfoldTheme.screenPadding)
            }
            .evenfoldScreen()
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
            .fullScreenCover(item: $openArticle) { source in
                SafariView(url: source.url)
                    .ignoresSafeArea()
            }
            .sheet(item: $infoSource) { source in
                SourceInfoSheet(source: source)
                    .evenfoldSheet()
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// One article: outlet name and lean, its headline, and a "Read article" link.
    /// Press and hold for facts about the outlet.
    private func row(_ source: Source) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
                Text(source.name)
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                if let lean = leanTitle(for: source.name) {
                    Text(lean)
                        .font(EvenfoldTheme.Fonts.note)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }
            }
            // The outlet's own headline, when it's known.
            if let title = source.title {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                openArticle = source
            } label: {
                Label("Read article", systemImage: "arrow.up.right")
                    .labelStyle(.titleAndIcon)
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }
            .buttonStyle(.plain)
            .padding(.top, EvenfoldTheme.gapTiny)
            .accessibilityHint("Opens \(source.name)'s article")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .padding(.vertical, 14)
        .contentShape(.rect)
        .contextMenu {
            Button("About \(source.name)", systemImage: "info.circle") {
                infoSource = source
            }
        }
    }

    /// The outlet's lean, e.g. "Centre-left": an independent rating if there is one,
    /// otherwise the lean the app's feeds use. `nil` when it isn't known.
    private func leanTitle(for name: String) -> String? {
        if let info = SourceDirectory.info(for: name), info.hasRating {
            return info.lean.title
        }
        let lean: Lean = switch RSSFeeds.lean(of: name) {
        case .left: .left
        case .centreLeft: .centreLeft
        case .centre: .centre
        case .centreRight: .centreRight
        case .right: .right
        case .unknown: .unknown
        }
        return lean == .unknown ? nil : lean.title
    }
}

#Preview("Sources") {
    SourcesSheet(sources: FoldStory.samples[0].sources)
}
