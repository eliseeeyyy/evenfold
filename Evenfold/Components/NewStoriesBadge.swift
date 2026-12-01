import SwiftUI

/// The "● 3 new" glass capsule next to "Today", shown when newer stories are waiting.
/// Tapping it shows them (the screen scrolls to the top and they slide in).
struct NewStoriesBadge: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(EvenfoldTheme.textPrimary)
                    .frame(width: 7, height: 7)
                Text("\(count) new")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }
        }
        .buttonStyle(.glass)
        .accessibilityLabel(String(AttributedString(localized: "^[\(count) new story](inflect: true)").characters))
        .accessibilityHint("Shows the newest stories at the top")
    }
}

#Preview("NewStoriesBadge") {
    NewStoriesBadge(count: 3) {}
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .preferredColorScheme(.dark)
}
