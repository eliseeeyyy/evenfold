import SwiftUI

/// Lets people choose which countries the Topics feed searches.
/// The choice is saved as country codes, e.g. "de,fr,it". Empty means all of Europe.
struct FollowingCountriesView: View {
    @Binding var countryCodesText: String
    @Environment(\.dismiss) private var dismiss

    /// The chosen country codes. Empty means all of Europe.
    private var chosenCodes: Set<String> {
        Set(countryCodesText.split(separator: ",").map(String.init))
    }

    private var isAllEurope: Bool {
        chosenCodes.isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: allEuropeBinding) {
                        Label("All of Europe", systemImage: "globe.europe.africa")
                    }
                } footer: {
                    Text("The biggest news countries load first. You can load more at the bottom of the feed.")
                }
                .listRowBackground(EvenfoldTheme.card)

                // Only shown when picking countries one by one.
                if !isAllEurope {
                    Section("Countries") {
                        ForEach(Country.europe) { country in
                            Toggle(country.name, isOn: binding(for: country))
                                // Keep at least one country, otherwise the feed would be empty.
                                .disabled(chosenCodes == [country.code])
                        }
                    }
                    .listRowBackground(EvenfoldTheme.card)
                }
            }
            .listStyle(.insetGrouped)
            // Switches use a grey "on" colour, so the white knob still shows.
            .tint(EvenfoldTheme.toggleOn)
            .evenfoldList()
            .navigationTitle("Countries")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    /// Turning "All of Europe" off starts with every country ticked, so you can untick some.
    private var allEuropeBinding: Binding<Bool> {
        Binding {
            isAllEurope
        } set: { isOn in
            countryCodesText = isOn ? "" : Country.europe.map(\.code).joined(separator: ",")
        }
    }

    /// Ticks or unticks one country.
    private func binding(for country: Country) -> Binding<Bool> {
        Binding {
            chosenCodes.contains(country.code)
        } set: { isOn in
            var codes = chosenCodes
            if isOn {
                codes.insert(country.code)
            } else {
                codes.remove(country.code)
            }
            countryCodesText = codes.sorted().joined(separator: ",")
        }
    }
}

#Preview("Following countries") {
    @Previewable @State var codes = "de,fr,it"
    FollowingCountriesView(countryCodesText: $codes)
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
