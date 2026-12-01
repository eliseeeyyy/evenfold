import SwiftUI

/// "Highlights": the person's text with each sentence marked by how it's written.
/// Monochrome, so each kind looks different without colour:
/// fact = bright grey box, opinion = dim grey box, claim = dashed underline, neutral = plain.
/// Tapping a marked sentence explains why it got that label.
struct HighlightsView: View {
    let segments: [TextSegment]
    let labels: [Int: SentenceLabel]
    let isLabelling: Bool

    /// The sentence whose explanation is showing.
    @State private var selected: SelectedSentence?

    /// The three labels that get marked, in legend order.
    private static let highlighted: [SentenceKind] = [.fact, .opinion, .claim]

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            legend
            summaryLine

            highlightedText
                .evenfoldCard()
                .popover(item: $selected) { sentence in
                    explanation(for: sentence)
                        // A real popover on iPhone too, not a full sheet.
                        .presentationCompactAdaptation(.popover)
                }

            Text("Labelled on-device by Apple Intelligence, by how each sentence is written — not whether it's true.")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Legend and summary

    /// A small sample of each mark, with its name.
    private var legend: some View {
        HStack(spacing: EvenfoldTheme.screenPadding) {
            ForEach(Self.highlighted, id: \.self) { kind in
                HStack(spacing: EvenfoldTheme.gapTiny + 2) {
                    swatch(for: kind)
                    Text(kind.title)
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A tiny box for facts and opinions, or a dashed line for claims.
    @ViewBuilder
    private func swatch(for kind: SentenceKind) -> some View {
        if kind == .claim {
            Rectangle()
                .stroke(EvenfoldTheme.textPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                .frame(width: 16, height: 1.5)
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Self.background(for: kind))
                .frame(width: 16, height: 16)
        }
    }

    /// e.g. "8 facts · 5 opinions · 2 claims", or a note while it's still working.
    private var summaryLine: some View {
        let counts = Dictionary(grouping: labels.values, by: \.kind).mapValues(\.count)
        let facts = counts[.fact] ?? 0
        let opinions = counts[.opinion] ?? 0
        let claims = counts[.claim] ?? 0

        return Group {
            if isLabelling && labels.isEmpty {
                Text("Labelling sentences…")
            } else if !isLabelling && labels.isEmpty {
                Text("These sentences couldn't be labelled.")
            } else {
                Text("^[\(facts) fact](inflect: true) · ^[\(opinions) opinion](inflect: true) · ^[\(claims) claim](inflect: true)")
            }
        }
        .font(EvenfoldTheme.Fonts.rowTitle)
        .foregroundStyle(EvenfoldTheme.textPrimary)
    }

    // MARK: - The text

    /// The whole text as one `Text`, so it wraps naturally like a paragraph.
    /// Each labelled sentence is marked and acts as a link
    /// (a made-up "evenfold-sentence://3" address), so tapping it can show its explanation.
    private var highlightedText: some View {
        Text(attributedText)
            .font(EvenfoldTheme.Fonts.body)
            .lineSpacing(4)
            .foregroundStyle(EvenfoldTheme.textPrimary)
            // Keep links looking like normal text.
            .tint(EvenfoldTheme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "evenfold-sentence", let index = Int(url.host() ?? "") {
                    selected = SelectedSentence(index: index)
                }
                return .handled
            })
            .accessibilityHint("Marked sentences are links. Activate one to hear why it got its label.")
    }

    private var attributedText: AttributedString {
        var result = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            if let index = segment.sentenceIndex, let label = labels[index], label.kind != .neutral {
                if label.kind == .claim {
                    piece.underlineStyle = Text.LineStyle(pattern: .dash, color: EvenfoldTheme.textPrimary)
                } else {
                    piece.backgroundColor = Self.background(for: label.kind)
                }
                piece.link = URL(string: "evenfold-sentence://\(index)")
            }
            result += piece
        }
        return result
    }

    // MARK: - Explanation popover

    private func explanation(for selected: SelectedSentence) -> some View {
        let label = labels[selected.index]
        let sentence = segments.first { $0.sentenceIndex == selected.index }?.text ?? ""

        return VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            if let label {
                Text(label.kind.title)
                    .evenfoldSectionLabel()

                Text(verbatim: "“\(sentence)”")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .lineLimit(3)

                if !label.reason.isEmpty {
                    Text(label.reason)
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 280, alignment: .leading)
        .padding(EvenfoldTheme.screenPadding)
        .presentationBackground(EvenfoldTheme.card)
    }

    // MARK: - Marks

    /// The grey box behind facts (brighter) and opinions (dimmer). Claims are underlined instead.
    static func background(for kind: SentenceKind) -> Color {
        switch kind {
        case .fact: EvenfoldTheme.factMark
        case .opinion: EvenfoldTheme.opinionMark
        case .claim, .neutral: .clear
        }
    }
}

/// Which sentence's explanation is open. (A popover needs something `Identifiable`.)
private struct SelectedSentence: Identifiable {
    let index: Int
    var id: Int { index }
}

#Preview("Highlights") {
    HighlightsPreview()
        .preferredColorScheme(.dark)
}

/// Sample text with sample labels (not from the model).
private struct HighlightsPreview: View {
    private let segments = SentenceLabeler.segments(in: "The council voted on Monday to add 40 new bus stops. This is a brilliant step for the city. The plan will halve traffic within a year. Residents can comment until March.")
    private let labels: [Int: SentenceLabel] = [
        0: SentenceLabel(kind: .fact, reason: "A dated event with a number that can be checked."),
        1: SentenceLabel(kind: .opinion, reason: "\"Brilliant\" is a judgement."),
        2: SentenceLabel(kind: .claim, reason: "Stated as certain, but the text gives no evidence."),
        3: SentenceLabel(kind: .fact, reason: "A checkable date."),
    ]

    var body: some View {
        ScrollView {
            HighlightsView(segments: segments, labels: labels, isLabelling: false)
                .padding(EvenfoldTheme.screenPadding)
        }
        .evenfoldScreen()
    }
}
