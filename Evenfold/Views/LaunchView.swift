import SwiftUI

/// Shown for a moment when the app opens, about 1 second in total.
/// It looks exactly like the system launch screen (the "LaunchLogo" image at its natural size,
/// centred on the whole screen, on the "LaunchBackground" colour), so there's no jump:
/// both follow the iPhone's Light/Dark setting (white with the dark logo, or black with the white one).
/// At 0.7 s the logo grows very slightly while everything fades out (0.3 s) into Today.
/// With Reduce Motion on, it only fades.
struct LaunchView: View {
    /// Called when the fade-out is done, so the app can remove this view.
    var onFinish: () -> Void

    /// True once the fade-out has started.
    @State private var isFadingOut = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            // The image's natural size (no resizing), like the system launch screen.
            Image("LaunchLogo")
                .scaleEffect(isFadingOut && !reduceMotion ? 1.06 : 1)
        }
        // Centred on the whole screen: the system launch screen ignores the safe areas too.
        .ignoresSafeArea()
        .opacity(isFadingOut ? 0 : 1)
        // VoiceOver reads it as one item: "Evenfold".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evenfold")
        .task {
            // Hold the logo until 0.7 s (the app keeps loading underneath), then fade into Today.
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeOut(duration: 0.3)) {
                isFadingOut = true
            } completion: {
                onFinish()
            }
        }
    }
}

#Preview("Launch") {
    LaunchView(onFinish: {})
}
