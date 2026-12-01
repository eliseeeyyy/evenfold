import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// The person's reading choices from the "Aa" sheet: text size, font and line spacing.
/// Saved with @AppStorage, so they're kept between launches and shared by every screen.
///
/// Use it inside a view with `private var reading = ReadingSettings()`; the view then updates
/// whenever a setting changes. Apply it to Fold text with `.readingStyle(.body, reading)`.
///
/// It works on top of Dynamic Type and Bold Text: sizes are Apple text styles (so they still
/// grow with the iPhone's text size), and the system font turns bold by itself with Bold Text.
struct ReadingSettings: DynamicProperty {
    /// 0 to 4: two steps smaller, the default (2), and two steps larger.
    @AppStorage("readingTextSize") var textSize = 2
    /// True for the serif font, false for the system font.
    @AppStorage("readingSerif") var usesSerif = false
    /// True for comfortable spacing (about 1.45× line height), false for compact.
    @AppStorage("readingComfortable") var isComfortable = true
    /// The iPhone's text size (Dynamic Type). Read here so line spacing updates when it changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The text-size steps, smallest first.
    static let sizeSteps = 0...4
    static let defaultSize = 2

    /// The kinds of Fold text, each with its own starting size.
    enum Role {
        /// "In short": a little larger (title 3 by default).
        case lead
        /// Facts, both sides, and other reading text (body by default).
        case body
        /// The full summary on the wide side of the slidable fold (headline by default).
        case slider
    }

    /// Apple's text styles, smallest to largest. Moving up or down this list keeps Dynamic Type working.
    private static let styles: [Font.TextStyle] = [.footnote, .subheadline, .callout, .body, .title3, .title2, .title]

    /// The text style for a role, moved up or down by the chosen size step.
    func textStyle(for role: Role) -> Font.TextStyle {
        let base: Font.TextStyle = switch role {
        case .lead: .title3
        case .body: .body
        case .slider: .title3
        }
        let baseIndex = Self.styles.firstIndex(of: base) ?? 3
        let index = min(max(baseIndex + (textSize - Self.defaultSize), 0), Self.styles.count - 1)
        return Self.styles[index]
    }

    /// The font for a role: the chosen size and font (system or serif).
    func font(for role: Role) -> Font {
        Font.system(textStyle(for: role), design: usesSerif ? .serif : .default)
    }

    /// The gap between lines for a role: about 0.45× the text size when comfortable (1.45× line height),
    /// 0.15× when compact. Uses the current Dynamic Type size, so it grows with the text.
    func lineSpacing(for role: Role) -> CGFloat {
        let factor: CGFloat = isComfortable ? 0.45 : 0.15
        return pointSize(of: textStyle(for: role)) * factor
    }

    /// The size in points of a text style at the iPhone's current text size.
    private func pointSize(of style: Font.TextStyle) -> CGFloat {
        #if canImport(UIKit)
        let uiStyle: UIFont.TextStyle = switch style {
        case .footnote: .footnote
        case .subheadline: .subheadline
        case .callout: .callout
        case .title3: .title3
        case .title2: .title2
        case .title: .title1
        default: .body
        }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        return UIFont.preferredFont(forTextStyle: uiStyle, compatibleWith: traits).pointSize
        #else
        return 17
        #endif
    }
}

extension View {
    /// Applies the person's reading settings (size, font, spacing) to Fold text.
    func readingStyle(_ role: ReadingSettings.Role, _ settings: ReadingSettings) -> some View {
        self
            .font(settings.font(for: role))
            .fontDesign(settings.usesSerif ? .serif : .default)
            .lineSpacing(settings.lineSpacing(for: role))
    }
}
