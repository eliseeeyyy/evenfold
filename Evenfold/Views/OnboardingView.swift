import SwiftUI

/// The welcome screens, shown only the first time the app opens.
/// Three steps: Welcome (Apple "What's New" style), pick your country, and Daily Fold.
struct OnboardingView: View {
    /// Set to `true` at the end, so these screens never show again (see `RootView`).
    @AppStorage("hasFinishedOnboarding") private var hasFinishedOnboarding = false
    /// The same saved country the rest of the app uses.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code
    /// The Daily Fold time, in minutes after midnight (8:00 = 480).
    @AppStorage("dailyFoldMinutes") private var dailyFoldMinutes = 8 * 60
    /// Whether the person turned on the Daily Fold.
    @AppStorage("dailyFoldEnabled") private var dailyFoldEnabled = false

    /// The steps, in order.
    private enum Step {
        case welcome, country, dailyFold
    }

    @State private var step: Step = .welcome
    /// The country picked on the country step. Empty until one is chosen.
    @State private var pickedCountryCode = ""
    /// The Daily Fold time shown in the time picker.
    @State private var dailyTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
    /// True while waiting for the "Allow notifications?" answer.
    @State private var isTurningOn = false
    /// What's typed in the country search box.
    @State private var countrySearch = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation {
        EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcomeStep
                case .country: countryStep
                case .dailyFold: dailyFoldStep
                }
            }
            .frame(maxHeight: .infinity)
            .transition(.opacity)

            bottomButtons
                .padding(.horizontal, EvenfoldTheme.gapLarge)
                .padding(.bottom, EvenfoldTheme.screenPadding)
        }
        .evenfoldScreen()
        .animation(animation, value: step)
        .onAppear {
            // Show the saved Daily Fold time in the picker.
            dailyTime = Calendar.current.date(
                bySettingHour: dailyFoldMinutes / 60, minute: dailyFoldMinutes % 60, second: 0, of: .now
            ) ?? dailyTime
        }
    }

    // MARK: - 1. Welcome

    private var welcomeStep: some View {
        ScrollView {
            WelcomeContent()
                .padding(.horizontal, EvenfoldTheme.gapLarge)
                .padding(.top, EvenfoldTheme.gapHuge)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - 2. Pick your country

    private var countryStep: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            Text("Pick Your Country")
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.top, EvenfoldTheme.gapHuge)
                .accessibilityAddTraits(.isHeader)

            TextField("Search countries", text: $countrySearch)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, EvenfoldTheme.screenPadding)
                .frame(minHeight: 44)
                .background(EvenfoldTheme.card, in: .capsule)
                .padding(.horizontal, EvenfoldTheme.screenPadding)

            CountryList(countries: matchingCountries, selectedCode: pickedCountryCode) { country in
                pickedCountryCode = country.code
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if matchingCountries.isEmpty {
                    ContentUnavailableView.search(text: countrySearch)
                }
            }
        }
    }

    /// Countries whose name matches the search box (or all of them).
    private var matchingCountries: [Country] {
        countrySearch.isEmpty
            ? Country.europe
            : Country.europe.filter { $0.name.localizedStandardContains(countrySearch) }
    }

    // MARK: - 3. Daily Fold

    private var dailyFoldStep: some View {
        ScrollView {
            VStack(spacing: EvenfoldTheme.gapLarge) {
                Image(systemName: "sun.horizon")
                    .font(.system(size: 56))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityHidden(true)

                Text("Daily Fold")
                    .font(EvenfoldTheme.Fonts.title)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Text("Get one balanced story every morning.")
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .multilineTextAlignment(.center)

                DatePicker("Every morning at", selection: $dailyTime, displayedComponents: .hourAndMinute)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .evenfoldCard()
            }
            .padding(.horizontal, EvenfoldTheme.gapLarge)
            .padding(.top, EvenfoldTheme.gapHuge)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Buttons

    @ViewBuilder
    private var bottomButtons: some View {
        switch step {
        case .welcome:
            Button("Continue") {
                withAnimation(animation) { step = .country }
            }
            .buttonStyle(.evenfoldPrimary)

        case .country:
            Button("Continue") {
                selectedCountryCode = pickedCountryCode
                withAnimation(animation) { step = .dailyFold }
            }
            .buttonStyle(.evenfoldPrimary)
            // Continue only works once a country is chosen.
            .disabled(pickedCountryCode.isEmpty)
            .padding(.top, EvenfoldTheme.gapMedium)

        case .dailyFold:
            VStack(spacing: EvenfoldTheme.gapSmall) {
                Button("Turn On Daily Fold") {
                    Task { await turnOnDailyFold() }
                }
                .buttonStyle(.evenfoldPrimary)
                .disabled(isTurningOn)

                Button("Not Now") {
                    finish()
                }
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                // A full-width, 44 pt tall tap area, not just the words.
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
        }
    }

    // MARK: - Actions

    /// Saves the time, asks for notification permission, schedules the Daily Fold, then finishes.
    /// If the person says no, the app still opens; they can turn it on later in Settings.
    private func turnOnDailyFold() async {
        isTurningOn = true
        let parts = Calendar.current.dateComponents([.hour, .minute], from: dailyTime)
        let hour = parts.hour ?? 8
        let minute = parts.minute ?? 0
        dailyFoldMinutes = hour * 60 + minute
        dailyFoldEnabled = await DailyFoldScheduler.turnOn(hour: hour, minute: minute)
        isTurningOn = false
        finish()
    }

    /// Never show the welcome screens again, and open the app.
    private func finish() {
        if !pickedCountryCode.isEmpty {
            selectedCountryCode = pickedCountryCode
        }
        hasFinishedOnboarding = true
    }
}

/// The Apple "What's New"-style welcome: the app icon, "Welcome to Evenfold",
/// and three rows explaining the idea. Also shown in Settings › How Evenfold Works.
struct WelcomeContent: View {
    var body: some View {
        VStack(spacing: EvenfoldTheme.gapHuge) {
            VStack(spacing: EvenfoldTheme.gapLarge) {
                // The app icon: the Evenfold mark on a rounded tile.
                EvenfoldMark(size: 52)
                    .frame(width: 96, height: 96)
                    .background(EvenfoldTheme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                Text("Welcome to Evenfold")
                    .font(EvenfoldTheme.Fonts.title)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                FeatureRow(
                    symbol: "checkmark.seal",
                    title: "Facts First",
                    text: "Every story starts with what all outlets agree on."
                )
                FeatureRow(
                    symbol: "rectangle.split.2x1",
                    title: "Both Sides",
                    text: "Slide the fold to see how each side tells the same story."
                )
                FeatureRow(
                    symbol: "lock",
                    title: "Private by Design",
                    text: "Folds are made on your iPhone. What you read stays on it."
                )
            }
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }
}

/// One row on the welcome screen: a symbol, a bold title and a line of secondary text.
private struct FeatureRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: EvenfoldTheme.screenPadding) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .frame(width: 44)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                Text(text)
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Onboarding") {
    OnboardingView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
