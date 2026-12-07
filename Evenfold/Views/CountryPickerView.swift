import SwiftUI

/// A searchable list of European countries with a checkmark on the chosen one.
/// It's the Europe tab, and the Country row in Settings.
/// It has no navigation stack of its own, so the screen that shows it provides one.
struct CountryPickerView: View {
    /// The chosen country's code, shared with the rest of the app.
    @Binding var selectedCode: String
    /// True in Settings, where picking a country goes back a page. False on the Europe tab.
    var closesOnChoose = true
    /// Called after a country is picked (e.g. the Europe tab goes back to Today).
    var onChoose: () -> Void = {}

    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss

    /// Countries that match the search text (or all of them if it's empty).
    private var filteredCountries: [Country] {
        searchText.isEmpty
            ? Country.europe
            : Country.europe.filter { $0.name.localizedStandardContains(searchText) }
    }

    var body: some View {
        CountryList(countries: filteredCountries, selectedCode: selectedCode) { country in
            choose(country)
        }
        .searchable(text: $searchText, prompt: "Search countries")
        .overlay {
            // A friendly message when nothing matches the search.
            if filteredCountries.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    /// Saves the country, then goes back (or tells the Europe tab).
    private func choose(_ country: Country) {
        selectedCode = country.code
        onChoose()
        if closesOnChoose {
            dismiss()
        }
    }
}

/// The list of countries in one rounded group, with a checkmark next to the chosen one.
/// Countries Evenfold doesn't have news for yet are greyed out with "Coming soon";
/// tapping one shows a small sheet where people can ask to be told when it's added.
/// Used by the country picker and the welcome screens.
struct CountryList: View {
    let countries: [Country]
    let selectedCode: String
    let onChoose: (Country) -> Void

    /// The "Coming soon" country that was tapped, if any.
    @State private var comingSoon: Country?

    var body: some View {
        // ScrollViewReader lets us jump to the current country when the list appears.
        ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(countries) { country in
                        row(for: country)
                            .listRowBackground(EvenfoldTheme.card)
                            .listRowSeparatorTint(EvenfoldTheme.separator)
                            .id(country.code)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .evenfoldList()
            .onAppear {
                proxy.scrollTo(selectedCode, anchor: .center)
            }
            .sheet(item: $comingSoon) { country in
                ComingSoonSheet(country: country)
                    .evenfoldSheet()
            }
        }
    }

    @ViewBuilder
    private func row(for country: Country) -> some View {
        if RSSFeeds.hasNews(for: country.code) {
            Button {
                onChoose(country)
            } label: {
                HStack {
                    Text(country.name)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    Spacer()
                    // News, but no Folds yet (only the UK and Ireland have Folds for now).
                    if !ServerFolds.foldedCountries.contains(country.code) {
                        Text("Folds coming soon")
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                    }
                    // Checkmark next to the current country.
                    if country.code == selectedCode {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                    }
                }
            }
            .accessibilityAddTraits(country.code == selectedCode ? .isSelected : [])
        } else {
            // No news source yet: greyed out, and tapping explains instead of choosing it.
            Button {
                comingSoon = country
            } label: {
                HStack {
                    Text(country.name)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                    Spacer()
                    Text("Coming soon")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                }
            }
            .accessibilityHint("Evenfold doesn't have news from this country yet")
        }
    }
}

/// "We're adding Belgium soon", with a "Notify me" button.
/// Tapping it saves the country on this device, so we can see later which countries people want.
struct ComingSoonSheet: View {
    let country: Country

    /// Countries people asked for, saved on this device as codes, e.g. "be,no".
    @AppStorage("requestedCountryCodes") private var requestedCodesText = ""
    @Environment(\.dismiss) private var dismiss

    private var requestedCodes: [String] {
        requestedCodesText.split(separator: ",").map(String.init)
    }

    private var isRequested: Bool {
        requestedCodes.contains(country.code)
    }

    var body: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            EvenfoldMark(size: 40)
                .padding(.bottom, EvenfoldTheme.gapTiny)

            Text("We're adding \(country.name) soon")
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .multilineTextAlignment(.center)

            Text("Evenfold doesn't have English-language news from \(country.name) yet.")
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: EvenfoldTheme.gapSmall)

            Button {
                requestedCodesText = (requestedCodes + [country.code]).joined(separator: ",")
            } label: {
                Label(isRequested ? "We'll let you know" : "Notify me", systemImage: isRequested ? "checkmark" : "bell")
            }
            .buttonStyle(.evenfoldPrimary)
            .disabled(isRequested)
            .sensoryFeedback(.success, trigger: isRequested)
        }
        .padding(EvenfoldTheme.gapLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .presentationDetents([.height(300)])
    }
}

#Preview("Europe") {
    @Previewable @State var code = "de"
    NavigationStack {
        CountryPickerView(selectedCode: $code, closesOnChoose: false)
            .navigationTitle("Europe")
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
}

#Preview("Coming soon sheet") {
    ComingSoonSheet(country: Country.with(code: "be"))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
