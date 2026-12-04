import SwiftUI

/// Shown for a moment when the app opens, about 1 second in total:
/// 1. It starts exactly like the system launch screen (the "LaunchLogo" image at its natural size,
///    centred on the whole screen, on the "LaunchBackground" colour), so there's no jump.
/// 2. If Evenfold's Appearance differs from the iPhone's (e.g. Light in Evenfold, Dark on the
///    iPhone), it cross-fades to Evenfold's look over 0.35 s instead of snapping.
/// 3. At 0.7 s the logo grows very slightly while everything fades out (0.3 s) into Today.
///    With Reduce Motion on, it only fades.
struct LaunchView: View {
    /// Called when the fade-out is done, so the app can remove this view.
    var onFinish: () -> Void

    /// True once Evenfold's own look (Light or Dark) has faded in over the system's.
    @State private var showsAppLook = false
    /// True once the fade-out has started.
    @State private var isFadingOut = false
    /// Dark, Light or System, from Evenfold's Settings: the loading page uses the same look as the app.
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .dark
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // The system launch screen's look (the iPhone's Light/Dark setting)…
            launchScreen
                .environment(\.colorScheme, Self.systemColorScheme)
            // …with Evenfold's look fading in on top. When they're the same, nothing changes.
            launchScreen
                .environment(\.colorScheme, appearanceMode.colorScheme ?? Self.systemColorScheme)
                .opacity(showsAppLook ? 1 : 0)
        }
        .opacity(isFadingOut ? 0 : 1)
        // VoiceOver reads it as one item: "Evenfold".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evenfold")
        .task {
            // 1. Ease from the system's look into Evenfold's.
            withAnimation(.easeInOut(duration: 0.35)) {
                showsAppLook = true
            }
            // 2. Hold the logo until 0.7 s (the app keeps loading underneath).
            try? await Task.sleep(for: .milliseconds(700))
            // 3. Fade out into Today.
            withAnimation(.easeOut(duration: 0.3)) {
                isFadingOut = true
            } completion: {
                onFinish()
            }
        }
    }

    /// The background and the logo, centred on the whole screen like the system launch screen
    /// (which ignores the safe areas too). The logo keeps its natural size until the fade-out.
    private var launchScreen: some View {
        ZStack {
            Color("LaunchBackground")
            Image("LaunchLogo")
                .scaleEffect(isFadingOut && !reduceMotion ? 1.06 : 1)
        }
        .ignoresSafeArea()
    }

    /// The iPhone's own Light/Dark setting (what the system launch screen uses). The window's
    /// Light/Dark style is changed by Evenfold's Appearance setting, but the scene's isn't,
    /// so it's read from the scene.
    private static var systemColorScheme: ColorScheme {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}

#Preview("Launch") {
    LaunchView(onFinish: {})
}
