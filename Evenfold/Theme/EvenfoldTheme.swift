import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Every colour, size, font and animation in Evenfold, in one place.
/// Monochrome only: black, greys and white. Each colour has a light and a dark version,
/// and switches automatically with the Appearance setting.
enum EvenfoldTheme {

    // MARK: - Colours

    /// Behind every screen: pure black in dark mode, Apple's soft grey in light mode.
    static let background = adaptive(light: gray(0xF2F2F7), dark: gray(0x000000))
    /// Cards and rounded groups.
    static let card = adaptive(light: gray(0xFFFFFF), dark: gray(0x1C1C1E))
    /// Boxes inside cards, and pressed rows.
    static let cardInner = adaptive(light: gray(0xE5E5EA), dark: gray(0x2C2C2E))
    /// The left half of a fold (Side A).
    static let foldLeft = adaptive(light: gray(0xFFFFFF), dark: gray(0x222224))
    /// The right half of a fold (Side B).
    static let foldRight = adaptive(light: gray(0xEBEBED), dark: gray(0x18181A))
    /// Thin lines between rows.
    static let separator = adaptive(light: gray(0xC6C6C8), dark: gray(0x38383A))

    /// Headlines and body text.
    static let textPrimary = adaptive(light: gray(0x000000), dark: gray(0xFFFFFF))
    /// Reading text (summaries, facts, both sides): slightly softer than pure white, so long
    /// reading is easier on the eyes. Headlines stay pure white (`textPrimary`).
    static let textBody = adaptive(light: gray(0x1C1C1E), dark: gray(0xEBEBF0))
    /// Meta lines and supporting text.
    static let textSecondary = adaptive(
        light: Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255).opacity(0.6),
        dark: Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.6)
    )
    /// The quietest text: hints and small notes.
    static let textTertiary = adaptive(
        light: Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255).opacity(0.3),
        dark: Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.3)
    )

    /// A switch's track when it's on: grey, so the white knob still shows.
    static let toggleOn = adaptive(light: gray(0x3A3A3C), dark: gray(0x8E8E93))

    /// The main button: white with black text in dark mode, black with white text in light mode.
    static let buttonPrimary = textPrimary
    static let buttonPrimaryText = adaptive(light: gray(0xFFFFFF), dark: gray(0x000000))

    /// The fold's crease: a 1 pt line, with a soft shadow beside it.
    static let crease = adaptive(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.10))
    static let creaseShadow = adaptive(light: Color.black.opacity(0.10), dark: Color.black.opacity(0.35))

    /// Grey shapes standing in for text (or photos) while something loads.
    static let placeholder = adaptive(light: Color.black.opacity(0.08), dark: Color.white.opacity(0.10))

    /// Fact / opinion marks in Highlights: a stronger grey box for facts, a softer one for opinions.
    static let factMark = adaptive(light: Color.black.opacity(0.18), dark: Color.white.opacity(0.28))
    static let opinionMark = adaptive(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.12))

    /// News photos are the one place with colour: they're shown as they are.
    /// Change this to `true` to show them in black and white instead.
    static let photosInBlackAndWhite = false

    /// Makes a colour from a hex code, e.g. 0x1C1C1E. Only used for the values above.
    private static func gray(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// A colour that switches between its light and dark version with the appearance.
    private static func adaptive(light: Color, dark: Color) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #endif
    }

    // MARK: - Corners and spacing

    /// How rounded cards and groups are.
    static let cornerCard: CGFloat = 26
    /// How rounded smaller boxes inside cards are.
    static let cornerInner: CGFloat = 16
    /// Space between the screen edge and the content.
    static let screenPadding: CGFloat = 16
    /// Space inside cards.
    static let cardPadding: CGFloat = 20
    /// The widest reading text gets (on iPad and in landscape), centred.
    static let readingWidth: CGFloat = 600

    /// The gaps used between things, smallest to largest.
    static let gapTiny: CGFloat = 4
    static let gapSmall: CGFloat = 8
    static let gapMedium: CGFloat = 12
    static let gapLarge: CGFloat = 24
    /// Between the layers of the Fold page (headline, facts, both sides…), so each feels separate.
    static let gapSection: CGFloat = 32
    static let gapHuge: CGFloat = 40

    /// The card shape. "Continuous" corners curve smoothly, like Apple's own.
    static let cardShape = RoundedRectangle(cornerRadius: cornerCard, style: .continuous)
    /// The shape for boxes inside cards.
    static let innerShape = RoundedRectangle(cornerRadius: cornerInner, style: .continuous)

    // MARK: - Fonts
    // The system font only, using Apple's text styles, so everything grows with Dynamic Type.

    enum Fonts {
        /// Screen titles, e.g. "Today".
        static let title = Font.largeTitle.bold()
        /// The headline on the Fold page.
        static let detailTitle = Font.title.bold()
        /// Headlines on cards.
        static let headline = Font.title3.bold()
        /// Row titles, e.g. a story in a list.
        static let rowTitle = Font.headline
        /// Normal reading text.
        static let body = Font.body
        /// Meta lines: category, time, source.
        static let meta = Font.footnote
        /// Small uppercase section labels, e.g. "WHAT EVERYONE AGREES ON".
        static let sectionLabel = Font.footnote.weight(.semibold)
        /// Small notes, e.g. "Summarised on-device".
        static let note = Font.caption
        /// Text on buttons.
        static let button = Font.headline
    }

    // MARK: - Motion

    enum Motion {
        /// The standard movement: a quick, soft spring.
        static let standard = Animation.spring(duration: 0.35, bounce: 0.15)
        /// The fold snapping into place after it's let go.
        static let snap = Animation.spring(duration: 0.4, bounce: 0.25)
        /// Used instead of movement when Reduce Motion is on.
        static let reduced = Animation.easeInOut(duration: 0.2)

        /// The animation to use, given the person's Reduce Motion setting.
        static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? reduced : animation
        }
    }
}

// MARK: - Reusable styles

extension View {
    /// The screen background (pure black in dark mode) behind everything, including under the bars.
    func evenfoldScreen() -> some View {
        background(EvenfoldTheme.background.ignoresSafeArea())
    }

    /// The card look: 20 pt padding on the card colour, with 26 pt continuous corners.
    func evenfoldCard(padding: CGFloat = EvenfoldTheme.cardPadding) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EvenfoldTheme.card, in: EvenfoldTheme.cardShape)
    }

    /// The screen background behind a sheet (pop-up page).
    func evenfoldSheet() -> some View {
        presentationBackground(EvenfoldTheme.background)
    }

    /// Styles a List or Form: hides the list's own background and puts the screen background behind it.
    /// (Each row also needs `.listRowBackground(EvenfoldTheme.card)`.)
    func evenfoldList() -> some View {
        self
            .scrollContentBackground(.hidden)
            .evenfoldScreen()
    }

    /// Small uppercase heading style, e.g. "WHAT EVERYONE AGREES ON".
    func evenfoldSectionLabel() -> some View {
        self
            .textCase(.uppercase)
            .font(EvenfoldTheme.Fonts.sectionLabel)
            .foregroundStyle(EvenfoldTheme.textSecondary)
    }
}

// MARK: - Button styles

/// The main button: full width, white capsule with black text (black with white text in light mode).
struct EvenfoldPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(EvenfoldTheme.Fonts.button)
            .foregroundStyle(EvenfoldTheme.buttonPrimaryText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(EvenfoldTheme.buttonPrimary, in: .capsule)
            // Dims while pressed, and when the button can't be used yet.
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
    }
}

/// A row in a rounded group: turns slightly lighter while pressed, like Settings rows.
struct EvenfoldRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .background(configuration.isPressed ? EvenfoldTheme.cardInner : .clear)
    }
}

/// A whole card that shrinks very slightly while pressed.
struct EvenfoldCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .animation(EvenfoldTheme.Motion.standard, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == EvenfoldPrimaryButtonStyle {
    /// See `EvenfoldPrimaryButtonStyle`.
    static var evenfoldPrimary: EvenfoldPrimaryButtonStyle { EvenfoldPrimaryButtonStyle() }
}

extension ButtonStyle where Self == EvenfoldRowButtonStyle {
    /// See `EvenfoldRowButtonStyle`.
    static var evenfoldRow: EvenfoldRowButtonStyle { EvenfoldRowButtonStyle() }
}

extension ButtonStyle where Self == EvenfoldCardButtonStyle {
    /// See `EvenfoldCardButtonStyle`.
    static var evenfoldCard: EvenfoldCardButtonStyle { EvenfoldCardButtonStyle() }
}
