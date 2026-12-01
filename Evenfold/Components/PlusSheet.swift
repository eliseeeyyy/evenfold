import SwiftUI

/// Shown when someone without Evenfold+ taps an Evenfold+ feature.
/// A simple placeholder: the mark, "Evenfold+", one line about the feature, and "Coming soon".
/// This will be replaced by the real paywall later.
struct PlusSheet: View {
    /// One line about the feature they tapped, e.g. "See how outlets across Europe frame this story."
    let feature: LocalizedStringKey

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            EvenfoldMark(size: 56)
                .padding(.bottom, EvenfoldTheme.gapSmall)

            Text("Evenfold+")
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            Text(feature)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: EvenfoldTheme.gapLarge)

            // There's nothing to buy yet, so this just closes the sheet.
            Button("Coming soon") {
                dismiss()
            }
            .buttonStyle(.evenfoldPrimary)
        }
        .padding(EvenfoldTheme.gapLarge)
        .padding(.top, EvenfoldTheme.gapLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .presentationDetents([.medium])
        .evenfoldSheet()
    }
}

#Preview("Evenfold+ sheet") {
    PlusSheet(feature: "See how English-language outlets in each European country frame this story.")
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
