import SwiftUI
import SwiftData

/// Settings (a sheet opened from the gear on Today): Appearance, Daily Fold, News and About.
struct SettingsView: View {
    /// Dark, Light or System. Saved between launches and applied by `RootView`.
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .dark
    /// The same saved country Today uses, so both stay in sync.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code
    /// Whether the Daily Fold notification is on.
    @AppStorage("dailyFoldEnabled") private var dailyFoldEnabled = false
    /// The Daily Fold time, in minutes after midnight (8:00 = 480).
    @AppStorage("dailyFoldMinutes") private var dailyFoldMinutes = 8 * 60
    #if DEBUG
    /// Turning this back to `false` shows the welcome screens again (see `RootView`).
    @AppStorage("hasFinishedOnboarding") private var hasFinishedOnboarding = true
    #endif
    @Environment(\.dismiss) private var dismiss
    /// Whether Evenfold+ is on (the Developer switch below changes it while testing).
    @Bindable private var entitlements = EntitlementManager.shared
    #if DEBUG
    /// For the Developer section: every story thread, and every Fold that's in one.
    @Query private var threads: [StoryThread]
    @Query(filter: #Predicate<SavedFold> { $0.threadID != nil }) private var threadedFolds: [SavedFold]
    @Environment(\.modelContext) private var modelContext
    #endif

    private var selectedCountry: Country {
        Country.with(code: selectedCountryCode)
    }

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                dailyFoldSection
                newsSection
                aboutSection

                #if DEBUG
                // Only in builds run from Xcode, never in the App Store version.
                Section("Developer") {
                    // Unlocks Evenfold+ features (Deep dives) while testing, until the real paywall exists.
                    Toggle("Pretend I have Evenfold+", isOn: $entitlements.isPlus)
                        .tint(EvenfoldTheme.toggleOn)

                    // How far story linking has got: how many threads, and the biggest one.
                    LabeledContent("Story threads", value: threadStatus)

                    // A ready-made Deep dive, so it can be tried without waiting for 3 real Folds.
                    Button("Add Sample Deep Dive") {
                        addSampleDeepDive()
                    }
                    .disabled(hasSampleDeepDive)

                    Button("Show Welcome Again") {
                        dismiss()
                        hasFinishedOnboarding = false
                    }
                }
                .listRowBackground(EvenfoldTheme.card)
                #endif
            }
            .formStyle(.grouped)
            .evenfoldList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A white round checkmark that closes Settings.
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(EvenfoldTheme.buttonPrimaryText)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(EvenfoldTheme.buttonPrimary)
                    .accessibilityLabel("Done")
                }
            }
        }
    }

    #if DEBUG
    // MARK: - Developer

    /// e.g. "6 · biggest has 2 Folds".
    private var threadStatus: String {
        let counts = Dictionary(grouping: threadedFolds) { $0.threadID ?? "" }.mapValues(\.count)
        let biggest = counts.values.max() ?? 0
        return "\(threads.count) · biggest has \(biggest) Folds"
    }

    /// The sample Deep dive's ID, so it's only added once.
    private static let sampleThreadID = "sample-deep-dive"

    private var hasSampleDeepDive: Bool {
        threads.contains { $0.id == Self.sampleThreadID }
    }

    /// Adds a sample Deep dive ("Rent Cap Law", 4 updates over the last 9 days) to this device's storage.
    /// Its catch-up is written by Apple Intelligence the first time it's opened, like a real one.
    private func addSampleDeepDive() {
        let thread = StoryThread(topic: "Politics")
        thread.id = Self.sampleThreadID
        thread.title = "Rent Cap Law"
        modelContext.insert(thread)

        let base = FoldStory.samples[0]
        let updates: [(headline: String, fact: String, change: String, daysAgo: Double)] = [
            ("Government proposes a cap on yearly rent rises", "Ministers proposed capping rent rises at 3% a year.", "Ministers proposed the cap.", 9),
            ("MPs debate the rent cap plan", "MPs debated the plan for six hours on Tuesday.", "MPs debated the plan.", 6),
            ("Landlord groups warn the rent cap could cut supply", "Landlord groups said fewer homes might be let.", "Landlord groups warned about supply.", 3),
            ("Parliament passes the rent cap law", "The law passed by 312 votes to 298.", "Parliament passed the law.", 0),
        ]
        for (index, update) in updates.enumerated() {
            let story = FoldStory(
                id: "sample-deep-dive-\(index)",
                headline: update.headline,
                country: base.country,
                category: "Politics",
                publishedAt: .now.addingTimeInterval(-update.daysAgo * 86_400),
                facts: [update.fact],
                leftSide: base.leftSide,
                rightSide: base.rightSide,
                sources: base.sources
            )
            guard let data = try? JSONEncoder().encode(story) else { continue }
            let saved = SavedFold(story: story, articleIDs: [], storyData: data)
            saved.join(thread: thread.id, changeSummary: update.change)
            modelContext.insert(saved)
        }
        try? modelContext.save()
    }
    #endif

    // MARK: - Appearance

    /// Dark / Light / System, with a checkmark on the chosen one.
    private var appearanceSection: some View {
        Section {
            ForEach(AppearanceMode.allCases) { mode in
                Button {
                    appearanceMode = mode
                } label: {
                    HStack {
                        Text(mode.title)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                        Spacer()
                        if mode == appearanceMode {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                        }
                    }
                }
                .accessibilityAddTraits(mode == appearanceMode ? .isSelected : [])
            }
        } header: {
            Text("Appearance")
        } footer: {
            Text("System follows your iPhone's Light or Dark setting.")
        }
        .listRowBackground(EvenfoldTheme.card)
    }

    // MARK: - Daily Fold

    private var dailyFoldSection: some View {
        Section {
            Toggle("Daily Fold", isOn: dailyFoldBinding)
                .tint(EvenfoldTheme.toggleOn)

            if dailyFoldEnabled {
                DatePicker("Time", selection: dailyTimeBinding, displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("Daily Fold")
        } footer: {
            Text("One balanced story every morning, as a notification made on your iPhone.")
        }
        .listRowBackground(EvenfoldTheme.card)
    }

    /// Turning the switch on asks for notification permission and schedules the Daily Fold;
    /// turning it off stops it. If permission is refused, the switch stays off.
    private var dailyFoldBinding: Binding<Bool> {
        Binding {
            dailyFoldEnabled
        } set: { isOn in
            if isOn {
                dailyFoldEnabled = true
                Task { await schedule() }
            } else {
                DailyFoldScheduler.turnOff()
                dailyFoldEnabled = false
            }
        }
    }

    /// The saved time as a date for the time picker. Changing it reschedules the Daily Fold.
    private var dailyTimeBinding: Binding<Date> {
        Binding {
            Calendar.current.date(
                bySettingHour: dailyFoldMinutes / 60, minute: dailyFoldMinutes % 60, second: 0, of: .now
            ) ?? .now
        } set: { newTime in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newTime)
            dailyFoldMinutes = (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
            Task { await schedule() }
        }
    }

    /// Schedules the Daily Fold at the saved time.
    private func schedule() async {
        dailyFoldEnabled = await DailyFoldScheduler.turnOn(hour: dailyFoldMinutes / 60, minute: dailyFoldMinutes % 60)
    }

    // MARK: - News

    private var newsSection: some View {
        Section("News") {
            NavigationLink {
                CountryPickerView(selectedCode: $selectedCountryCode)
                    .navigationTitle("Country")
            } label: {
                LabeledContent("Country", value: selectedCountry.name)
            }

            // Follow topics across Europe (this used to be its own tab).
            NavigationLink("Topics") {
                TopicsView()
            }

            // The chart of what you've read.
            NavigationLink("Your Reading") {
                YourReadingView()
            }
        }
        .listRowBackground(EvenfoldTheme.card)
    }

    // MARK: - About

    private var aboutSection: some View {
        Section("About") {
            NavigationLink("How Evenfold Works") {
                ScrollView {
                    WelcomeContent()
                        .padding(EvenfoldTheme.screenPadding)
                }
                .evenfoldScreen()
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .listRowBackground(EvenfoldTheme.card)
    }
}

#Preview("Settings") {
    SettingsView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, FollowedTopic.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Settings · light") {
    SettingsView()
        .preferredColorScheme(.light)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, FollowedTopic.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
