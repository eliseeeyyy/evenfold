import SwiftUI
import SwiftData

/// The first view in the app. It plays the launch animation, then shows
/// the welcome screens on first launch, or the tab bar after that.
struct RootView: View {
    /// `false` until the welcome screens are finished. Saved on the device, so they only show once.
    @AppStorage("hasFinishedOnboarding") private var hasFinishedOnboarding = false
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
    }
}

#Preview("Root") {
    RootView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, FollowedTopic.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
