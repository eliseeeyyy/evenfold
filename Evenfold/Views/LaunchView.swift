import SwiftUI

/// The short animation shown when the app opens:
/// the Evenfold mark and name fade in on black, then the app appears.
struct LaunchView: View {
    /// Called when the animation is done, so the app can be shown.
    var onFinish: () -> Void

    /// True once the mark and name have faded in.
    @State private var isShowing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            EvenfoldMark(size: 56)
            Text("Evenfold")
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
        }
        .opacity(isShowing ? 1 : 0)
        // Rises slightly as it fades in (no movement with Reduce Motion).
        .offset(y: isShowing || reduceMotion ? 0 : EvenfoldTheme.gapSmall)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        // VoiceOver reads it as one item: "Evenfold".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evenfold")
        .task {
            withAnimation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion)) {
                isShowing = true
            }
            // A short pause so the name can be seen.
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 600 : 900))
            onFinish()
        }
    }
}

#Preview("Launch") {
    LaunchView(onFinish: {})
}
