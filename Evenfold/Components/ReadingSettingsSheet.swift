import SwiftUI

/// The small "Aa" sheet on the Fold page: text size, font and spacing,
/// with a preview line that changes as the settings change.
/// Changes are saved straight away (see `ReadingSettings`) and apply to all Fold text.
struct ReadingSettingsSheet: View {
    private var reading = ReadingSettings()
    @Environment(\.dismiss) private var dismiss

    /// The size slider works with decimals, so this turns the saved step (0–4) into one and back.
    private var sizeBinding: Binding<Double> {
        Binding {
            Double(reading.textSize)
        } set: { newValue in
            reading.textSize = Int(newValue.rounded())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.screenPadding) {
            HStack {
                Text("Text")
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .font(EvenfoldTheme.Fonts.rowTitle)
            }

            // A live preview in the current settings.
            Text("Facts first, then both sides. Change the text until it's comfortable to read.")
                .readingStyle(.body, reading)
                .foregroundStyle(EvenfoldTheme.textBody)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                .evenfoldCard(padding: EvenfoldTheme.gapMedium + 4)
                .animation(EvenfoldTheme.Motion.standard, value: reading.textSize)
                .accessibilityLabel("Preview")
                .accessibilityValue("Facts first, then both sides.")

            // Text size: 5 steps, from two smaller to two larger than the default.
            HStack(spacing: EvenfoldTheme.gapMedium) {
                Image(systemName: "textformat.size.smaller")
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .accessibilityHidden(true)
                Slider(value: sizeBinding, in: 0...4, step: 1) {
                    Text("Text size")
                }
                .accessibilityValue(sizeDescription)
                Image(systemName: "textformat.size.larger")
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .accessibilityHidden(true)
            }

            Picker("Font", selection: reading.$usesSerif) {
                Text("System").tag(false)
                Text("Serif").tag(true)
            }
            .pickerStyle(.segmented)

            Picker("Spacing", selection: reading.$isComfortable) {
                Text("Compact").tag(false)
                Text("Comfortable").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(EvenfoldTheme.cardPadding)
        .frame(maxHeight: .infinity, alignment: .top)
        .evenfoldScreen()
        .presentationDetents([.height(320)])
        .sensoryFeedback(.selection, trigger: reading.textSize)
    }

    /// What VoiceOver says for the size slider, e.g. "Default" or "Larger".
    private var sizeDescription: String {
        switch reading.textSize {
        case 0: String(localized: "Smallest")
        case 1: String(localized: "Smaller")
        case 3: String(localized: "Larger")
        case 4: String(localized: "Largest")
        default: String(localized: "Default")
        }
    }
}

#Preview("Aa sheet") {
    Color.black
        .sheet(isPresented: .constant(true)) {
            ReadingSettingsSheet()
                .evenfoldSheet()
        }
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
