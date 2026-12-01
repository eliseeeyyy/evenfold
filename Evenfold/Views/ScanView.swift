import SwiftUI

/// An old placeholder page for an "AI Scan" feature. Not shown anywhere in the app:
/// scanning now lives in Fold anything.
struct ScanView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: EvenfoldTheme.gapMedium) {
                Image(systemName: "sparkles")
                    .font(.system(size: 48))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityHidden(true)

                Text("AI Scan")
                    .font(EvenfoldTheme.Fonts.title)
                    .foregroundStyle(EvenfoldTheme.textPrimary)

                Text("Coming soon: scan the news with AI to get quick, balanced summaries.")
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(EvenfoldTheme.gapHuge)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .evenfoldScreen()
        }
    }
}

#Preview("Scan") {
    ScanView()
        .preferredColorScheme(.dark)
}
