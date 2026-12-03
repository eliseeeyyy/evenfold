import SwiftUI

/// The three places the slidable fold can rest.
enum FoldPosition: CaseIterable, Hashable {
    case sideA, both, sideB

    /// Where the crease sits, as a share of the width (0 = far left, 1 = far right).
    /// Leaning into Side A pushes the crease right, so Side A gets more room.
    var crease: CGFloat {
        switch self {
        case .sideA: 0.8
        case .both: 0.5
        case .sideB: 0.2
        }
    }

    var title: String {
        switch self {
        case .sideA: String(localized: "Side A")
        case .both: String(localized: "Both")
        case .sideB: String(localized: "Side B")
        }
    }

    /// The resting place closest to a crease position.
    static func nearest(to crease: CGFloat) -> FoldPosition {
        allCases.min { abs($0.crease - crease) < abs($1.crease - crease) } ?? .both
    }
}

/// Side A and Side B side by side, with a glass handle on the crease between them.
/// Drag the handle to give one side more room; let go and it snaps to Side A, Both or Side B.
/// The wide side shows its full summary, the narrow side just its letter,
/// and in the middle both show their short summaries.
struct FoldSlider: View {
    let sideA: FoldSide
    let sideB: FoldSide
    @Binding var position: FoldPosition
    /// The Fold's hard terms, underlined in the sides' summaries (tap one for its meaning).
    var terms: [Term] = []

    /// The crease's position while a finger is dragging it. `nil` when resting.
    @State private var dragCrease: CGFloat?
    /// Where the crease was when the drag started.
    @State private var dragStartCrease: CGFloat?
    /// Goes up by one at every snap, to play a light haptic each time.
    @State private var snapCount = 0

    /// The fold's height, growing with Dynamic Type so bigger text still fits.
    @ScaledMetric(relativeTo: .body) private var baseHeight: CGFloat = 216
    /// Text size, font and spacing from the "Aa" sheet, applied to both sides' text.
    private var reading = ReadingSettings()

    /// The fold's height: 216 pt, growing with Dynamic Type and with a larger reading size
    /// (12% per step), so bigger text still fits.
    private var height: CGFloat {
        baseHeight * (1 + 0.12 * CGFloat(reading.textSize - ReadingSettings.defaultSize))
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The narrowest and widest the crease can be dragged (20% to 80% of the width).
    private let creaseRange: ClosedRange<CGFloat> = 0.2...0.8

    /// Where the crease is right now: following the finger, or at its resting place.
    private var crease: CGFloat {
        dragCrease ?? position.crease
    }

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapSmall) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let creaseX = width * crease

                HStack(spacing: 0) {
                    panel(.sideA)
                        .frame(width: creaseX)
                    panel(.sideB)
                        .frame(width: width - creaseX)
                }
                // The crease line and its shadow, on the join between the panels.
                .overlay(alignment: .leading) {
                    FoldCrease()
                        .offset(x: creaseX)
                }
                // The glass handle, centred on the crease.
                .overlay(alignment: .leading) {
                    handle(width: width)
                        .offset(x: creaseX - Self.handleTouchWidth / 2)
                }
            }
            .frame(height: height)
            .clipShape(EvenfoldTheme.cardShape)
            // A light tap of haptic feedback each time the fold snaps into place.
            .sensoryFeedback(.impact(weight: .light), trigger: snapCount)
            // VoiceOver: one adjustable item. Swipe up or down to move between Side A, Both and Side B.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Fold")
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Swipe up or down to lean into a side")
            .accessibilityAdjustableAction { direction in
                let all = FoldPosition.allCases
                guard let index = all.firstIndex(of: position) else { return }
                switch direction {
                case .increment: snap(to: all[min(index + 1, all.count - 1)])
                case .decrement: snap(to: all[max(index - 1, 0)])
                @unknown default: break
                }
            }
            .accessibilityAction(named: FoldPosition.sideA.title) { snap(to: .sideA) }
            .accessibilityAction(named: FoldPosition.both.title) { snap(to: .both) }
            .accessibilityAction(named: FoldPosition.sideB.title) { snap(to: .sideB) }

            Text("Slide the fold to lean into a side")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Panels

    /// Which of the two panels.
    private enum Panel {
        case sideA, sideB
    }

    /// How much a panel shows, depending on how much room it has.
    private enum PanelContent {
        /// Wide: the full summary in a bigger font.
        case full
        /// Middle: the short 2–3 word summary.
        case short
        /// Narrow: just "A" or "B".
        case letter
    }

    /// Past these points one side counts as "wide" and the other as "narrow".
    /// They sit halfway between the middle and each end, so the look changes mid-drag.
    private func content(for panel: Panel) -> PanelContent {
        if crease >= 0.65 { return panel == .sideA ? .full : .letter }
        if crease <= 0.35 { return panel == .sideB ? .full : .letter }
        return .short
    }

    private func panel(_ panel: Panel) -> some View {
        let side = panel == .sideA ? sideA : sideB
        let letter = panel == .sideA ? "A" : "B"
        let content = content(for: panel)

        return ZStack(alignment: content == .letter ? .center : .topLeading) {
            switch content {
            case .letter:
                Text(verbatim: letter)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)

            case .short:
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    sideHeading(letter: letter)
                    Text(side.label)
                        .font(reading.font(for: .body).weight(.semibold))
                        .foregroundStyle(EvenfoldTheme.textBody)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    outletNames(side)
                }

            case .full:
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    sideHeading(letter: letter, label: side.label)
                    TermText(text: side.summary, terms: terms)
                        .readingStyle(.slider, reading)
                        .foregroundStyle(EvenfoldTheme.textBody)
                        // Shrinks a little rather than being cut off, if the summary is long.
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    outletNames(side)
                }
            }
        }
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: content == .letter ? .center : .topLeading)
        .background(panel == .sideA ? EvenfoldTheme.foldLeft : EvenfoldTheme.foldRight)
        // Keeps text inside the panel while it's narrow or changing size.
        .clipped()
        // A quick fade when the panel switches between letter, short and full.
        .animation(reduceMotion ? nil : EvenfoldTheme.Motion.standard, value: content)
        // Tapping a panel slides the fold towards it.
        .contentShape(.rect)
        .onTapGesture {
            snap(to: panel == .sideA ? .sideA : .sideB)
        }
    }

    /// The side's outlets in small text, e.g. "The Guardian, The Mirror".
    /// Nothing for the AI-written counter-view, which has no outlets.
    @ViewBuilder
    private func outletNames(_ side: FoldSide) -> some View {
        if !side.sourceNames.isEmpty {
            Text(verbatim: side.sourceNames.joined(separator: ", "))
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .lineLimit(2)
        }
    }

    /// The small "● SIDE A" heading, with the side's label after it when there's room.
    private func sideHeading(letter: String, label: String? = nil) -> some View {
        let dot = letter == "A" ? "●" : "○"
        let text = label.map { "\(dot) SIDE \(letter) · \($0)" } ?? "\(dot) SIDE \(letter)"
        return Text(verbatim: text)
            .evenfoldSectionLabel()
            .lineLimit(1)
    }

    // MARK: - Handle

    /// The handle's glass capsule, and the wider strip around it you can grab.
    private static let handleWidth: CGFloat = 30
    private static let handleHeight: CGFloat = 56
    private static let handleTouchWidth: CGFloat = 44

    /// The glass capsule with two small lines. Drag it to move the crease; tap it to centre.
    /// The area you can grab (44 pt wide, full height) is bigger than the capsule itself.
    private func handle(width: CGFloat) -> some View {
        HStack(spacing: EvenfoldTheme.gapTiny) {
            gripLine
            gripLine
        }
        .frame(width: Self.handleWidth, height: Self.handleHeight)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(width: Self.handleTouchWidth)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .onTapGesture {
            snap(to: .both)
        }
        .gesture(dragGesture(width: width))
    }

    private var gripLine: some View {
        Capsule()
            .fill(EvenfoldTheme.textSecondary)
            .frame(width: 1.5, height: 16)
    }

    // MARK: - Dragging and snapping

    /// Moves the crease with the finger, then snaps it to the nearest resting place.
    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: EvenfoldTheme.gapTiny)
            .onChanged { value in
                guard width > 0 else { return }
                // Remember where the crease started, then follow the finger from there.
                let start = dragStartCrease ?? position.crease
                dragStartCrease = start
                dragCrease = clamped(start + value.translation.width / width)
            }
            .onEnded { value in
                guard width > 0 else { return }
                let start = dragStartCrease ?? position.crease
                dragStartCrease = nil
                // Use where the finger was *heading*, so a quick flick carries the fold further.
                let landing = clamped(start + value.predictedEndTranslation.width / width)
                snap(to: FoldPosition.nearest(to: landing))
            }
    }

    /// Settles the fold at a resting place: with a spring, or instantly with Reduce Motion.
    private func snap(to target: FoldPosition) {
        withAnimation(reduceMotion ? nil : EvenfoldTheme.Motion.snap) {
            position = target
            dragCrease = nil
        }
        snapCount += 1
    }

    /// Keeps the crease between 20% and 80% of the width.
    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, creaseRange.lowerBound), creaseRange.upperBound)
    }

    /// What VoiceOver reads for the current position, including the text that's showing.
    private var accessibilityValue: String {
        switch position {
        case .sideA:
            "\(FoldPosition.sideA.title). \(sideA.label). \(sideA.summary) \(sideA.sourceNames.joined(separator: ", "))"
        case .sideB:
            "\(FoldPosition.sideB.title). \(sideB.label). \(sideB.summary) \(sideB.sourceNames.joined(separator: ", "))"
        case .both:
            "\(FoldPosition.both.title). \(FoldPosition.sideA.title): \(sideA.label). \(FoldPosition.sideB.title): \(sideB.label)."
        }
    }
}

#Preview("FoldSlider · all three positions") {
    let story = FoldStory.samples[0]
    ScrollView {
        VStack(spacing: EvenfoldTheme.gapLarge) {
            ForEach(FoldPosition.allCases, id: \.self) { position in
                FoldSlider(sideA: story.leftSide, sideB: story.rightSide, position: .constant(position))
            }
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
}

#Preview("FoldSlider · all three positions · light") {
    let story = FoldStory.samples[0]
    ScrollView {
        VStack(spacing: EvenfoldTheme.gapLarge) {
            ForEach(FoldPosition.allCases, id: \.self) { position in
                FoldSlider(sideA: story.leftSide, sideB: story.rightSide, position: .constant(position))
            }
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.light)
}

#Preview("FoldSlider · interactive") {
    @Previewable @State var position: FoldPosition = .both
    let story = FoldStory.samples[0]
    FoldSlider(sideA: story.leftSide, sideB: story.rightSide, position: $position)
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
}
