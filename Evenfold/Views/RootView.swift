import SwiftUI
import SwiftData

/// The first view in the app. It plays the launch animation, then shows
/// the welcome screens on first launch, or the tab bar after that.
struct RootView: View {
    /// `false` until the welcome screens are finished. Saved on the device, so they only show once.
    @AppStorage("hasFinishedOnboarding") private var hasFinishedOnboarding = false
    /// Dark, Light or System, chosen in Settings (Dark by default). Saved between launches.
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .dark
    /// True while the launch animation is playing, on top of the app.
    @State private var showsLaunch = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Group {
                if hasFinishedOnboarding {
                    MainTabView()
                } else {
                    OnboardingView()
                }
            }
            .transition(.opacity)
            // Fade from the welcome screens into the app.
            .animation(EvenfoldTheme.Motion.standard, value: hasFinishedOnboarding)

            // The launch animation. The app loads underneath it, then it fades away.
            if showsLaunch {
                LaunchView {
                    withAnimation(EvenfoldTheme.Motion.standard) {
                        showsLaunch = false
                    }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .evenfoldScreen()
        // Load Apple Intelligence into memory as soon as the app opens,
        // so the first Fold starts faster.
        .task {
            // Join Folds of the same ongoing story that were saved before linking worked well.
            StoryThreader().joinLoneFolds()
            await FoldGenerator.shared.prewarm()
        }
        // Start downloading the picked country's news straight away, during the launch
        // animation, so Today has it ready. (If Today asks at the same time, they share the download.)
        .task {
            let code = UserDefaults.standard.string(forKey: "selectedCountryCode") ?? Country.defaultCountry.code
            await CombinedNewsService().prefetchHeadlines(for: Country.with(code: code))
        }
        // Applies Dark / Light / System to the whole window: tabs, sheets and Safari too.
        #if os(iOS)
        .background(WindowAppearance(mode: appearanceMode))
        #else
        .preferredColorScheme(appearanceMode.colorScheme)
        #endif
    }
}

#if os(iOS)
/// An invisible helper that sets the window's light or dark style.
/// (`.preferredColorScheme` doesn't reliably switch back to "System",
/// so the window's own style is set instead, the same way UIKit does it.)
private struct WindowAppearance: UIViewRepresentable {
    let mode: AppearanceMode

    func makeUIView(context: Context) -> StyleView {
        StyleView()
    }

    // Runs every time `mode` changes.
    func updateUIView(_ view: StyleView, context: Context) {
        view.style = switch mode {
        case .dark: .dark
        case .light: .light
        case .system: .unspecified // "unspecified" means follow the iPhone's setting
        }
    }

    /// A tiny UIKit view that passes its style on to its window.
    final class StyleView: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { window?.overrideUserInterfaceStyle = style }
        }

        // Runs once the view is on screen, so `window` is ready.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}
#endif

#Preview("Root") {
    RootView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, FollowedTopic.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
