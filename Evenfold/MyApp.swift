import SwiftUI
import SwiftData

/// The app's starting point.
@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                // Black controls in light mode, white in dark mode.
                .tint(EvenfoldTheme.textPrimary)
        }
        // On-device storage for reading history, "Where do you stand?" answers, followed topics and Folds.
        .modelContainer(AppDatabase.container)
    }
}
