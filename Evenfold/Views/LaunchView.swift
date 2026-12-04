import SwiftUI

/// Shown for a moment when the app opens. It looks exactly like the system launch screen
/// (the "LaunchLogo" image at its natural size, centred on the whole screen, on the
/// "LaunchBackground" colour), so there's no jump when the app takes over.
/// It stays for 1 second in total: the logo shows for 0.7 s, then fades out (0.3 s) into Today.
struct LaunchView: View {
    /// Called when the fade-out is done, so the app can remove this view.
    var onFinish: () -> Void

    /// True once the fade-out has started.
    @State private var isFadingOut = false
    /// Dark, Light or System, from Evenfold's Settings: the loading page uses the same look as the app.
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .dark

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            // The image's natural size (no resizing), like the system launch screen.
            Image("LaunchLogo")
        }
        // Centred on the whole screen: the system launch screen ignores the safe areas too.
        .ignoresSafeArea()
        // Light: white with the dark logo. Dark: black with the white logo.
        // Follows Evenfold's Appearance setting ("System" follows the iPhone's).
        .environment(\.colorScheme, appearanceMode.colorScheme ?? Self.systemColorScheme)
        .opacity(isFadingOut ? 0 : 1)
        // VoiceOver reads it as one item: "Evenfold".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evenfold")
        .task {
            // Show the logo for 0.7 s (the app keeps loading underneath), then fade.
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeInOut(duration: 0.3)) {
                isFadingOut = true
            } completion: {
                onFinish()
            }
        }
    }

    /// The iPhone's own Light/Dark setting (for "System"). The window's Light/Dark style is
    /// changed by Evenfold's Appearance setting, but the scene's isn't, so it's read from the scene.
    private static var systemColorScheme: ColorScheme {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}

#Preview("Launch") {
    LaunchView(onFinish: {})
}
