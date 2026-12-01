import SwiftUI

/// Fold text with its hard terms (e.g. "coalition") underlined with dots.
/// Tapping an underlined term shows a small popover with the word in bold and its meaning.
///
/// How it works: the text becomes an `AttributedString` where each term is a link to a made-up
/// address like "evenfold-term://2" (the term's number). SwiftUI handles taps on links by itself,
/// so `OpenURLAction` catches that address and opens the popover instead of a web page.
struct TermText: View {
    let text: String
    let terms: [Term]

    /// The term whose meaning is showing, if any.
    @State private var shownTerm: ShownTerm?

    var body: some View {
        Text(attributedText)
            // Links normally use the app's tint; keep the underlined words the same colour as the text.
            .tint(EvenfoldTheme.textBody)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "evenfold-term", let index = Int(url.host() ?? ""), terms.indices.contains(index) {
                    shownTerm = ShownTerm(term: terms[index])
                    return .handled
                }
                return .systemAction
            })
            .popover(item: $shownTerm) { shown in
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    Text(shown.term.word)
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    Text(shown.term.meaning)
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textBody)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 280, alignment: .leading)
                .padding(EvenfoldTheme.screenPadding)
                .presentationBackground(EvenfoldTheme.card)
                // A real popover on iPhone too, not a full sheet.
                .presentationCompactAdaptation(.popover)
            }
            .accessibilityHint(terms.isEmpty ? "" : String(localized: "Underlined words are links. Activate one to hear what it means."))
    }

    /// The text, with every appearance of each term underlined with dots and turned into a link.
    private var attributedText: AttributedString {
        var result = AttributedString(text)
        for (index, term) in terms.enumerated() {
            guard let url = URL(string: "evenfold-term://\(index)") else { continue }
            var searchStart = result.startIndex
            // Every appearance, ignoring capitals and accents (e.g. "Coalition" and "coalition").
            while let range = result[searchStart...].range(of: term.word, options: [.caseInsensitive, .diacriticInsensitive]) {
                result[range].underlineStyle = Text.LineStyle(pattern: .dot, color: EvenfoldTheme.textSecondary)
                result[range].link = url
                searchStart = range.upperBound
            }
        }
        return result
    }
}

/// The term in the popover. (A popover needs something `Identifiable`.)
private struct ShownTerm: Identifiable {
    let term: Term
    var id: String { term.word }
}

#Preview("Underlined terms") {
    TermText(
        text: "Buildings must switch to heat pumps or district heating by 2030, under a new coalition plan.",
        terms: [
            Term(word: "heat pumps", meaning: "Machines that move warmth from the air or ground into a building, using electricity."),
            Term(word: "district heating", meaning: "A system that heats many buildings from one central plant through underground pipes."),
            Term(word: "coalition", meaning: "A government made of several parties that agree to work together."),
        ]
    )
    .font(.body)
    .lineSpacing(6)
    .foregroundStyle(EvenfoldTheme.textBody)
    .padding(EvenfoldTheme.screenPadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}
