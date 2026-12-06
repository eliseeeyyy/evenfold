import SwiftUI
import SwiftData

/// The app's native tab bar: Today, Europe, Saved, and Fold anything
/// (shown on its own at the end, in the search spot).
struct MainTabView: View {
    /// The app's tabs.
    enum AppTab: Hashable {
        case today, europe, saved, foldAnything
    }

    /// The app opens on Today.
    @State private var selectedTab: AppTab = .today
    /// Text shared from another app, waiting to be folded in Fold anything.
    @State private var foldAnythingRequest: FoldAnythingRequest?
    @Environment(\.scenePhase) private var scenePhase
    /// The same saved country the Today page uses.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code

    var body: some View {
        TabView(selection: $selectedTab) {
            // Today's news for your country.
            Tab("Today", systemImage: "newspaper", value: .today) {
                NewsView()
            }

            // Pick a country. Picking one goes back to Today.
            Tab("Europe", systemImage: "globe.europe.africa", value: .europe) {
                NavigationStack {
                    CountryPickerView(selectedCode: $selectedCountryCode, closesOnChoose: false) {
                        selectedTab = .today
                    }
                    .navigationTitle("Europe")
                }
            }

            // Every Fold kept on this device.
            Tab("Saved", systemImage: "bookmark", value: .saved) {
                SavedView()
            }

            // Scan, choose or paste any text to fold.
            Tab("Fold anything", systemImage: "plus.viewfinder", value: .foldAnything, role: .search) {
                FoldAnythingView(request: $foldAnythingRequest)
            }
        }
        // The tab bar shrinks while scrolling down, so there's more room to read.
        .tabBarMinimizeBehavior(.onScrollDown)
        // A tap on a Lock Screen widget opens the app with a link: evenfold://today goes to Today,
        // evenfold://fold/<id> goes to Today and opens that Daily Fold.
        .onOpenURL { url in
            guard let link = EvenfoldLink(url: url) else { return }
            selectedTab = .today
            if case .fold(let id) = link {
                LinkRouter.shared.pendingFoldID = id
            }
        }
        // Each time the app comes to the front, check for text shared from another app.
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active, let sharedText = SharedInbox.takeText() else { return }
            foldAnythingRequest = FoldAnythingRequest(text: sharedText)
            selectedTab = .foldAnything
        }
    }
}

#Preview("Tabs") {
    MainTabView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        // Temporary storage just for the preview, so nothing is saved.
        .modelContainer(for: [FoldReading.self, FollowedTopic.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
