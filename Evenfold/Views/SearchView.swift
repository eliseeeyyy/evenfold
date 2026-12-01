import SwiftUI

/// Search headlines in the country you've picked.
/// Not shown anywhere in the app right now (it used to be a tab).
struct SearchView: View {
    /// The same saved country the rest of the app uses.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code

    @State private var viewModel = SearchViewModel()
    @State private var searchText = ""

    private var selectedCountry: Country {
        Country.with(code: selectedCountryCode)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, EvenfoldTheme.screenPadding)
                    .padding(.bottom, EvenfoldTheme.gapHuge)
            }
            .evenfoldScreen()
            .navigationTitle("Search")
            .searchable(text: $searchText, prompt: "Search \(selectedCountry.name)")
            // Search only when the person taps Search on the keyboard,
            // so we don't use up news requests on every letter typed.
            .onSubmit(of: .search) {
                Task { await viewModel.search(searchText, countryCode: selectedCountryCode) }
            }
            // Clearing the search field clears the results.
            .onChange(of: searchText) {
                if searchText.isEmpty {
                    viewModel.reset()
                }
            }
            // Search again in the new country if it changes.
            .onChange(of: selectedCountryCode) {
                Task { await viewModel.search(searchText, countryCode: selectedCountryCode) }
            }
            .navigationDestination(for: Article.self) { article in
                ArticleDetailView(article: article)
            }
        }
    }

    /// Shows the right thing for the current search state.
    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle:
            ContentUnavailableView {
                Label("Search \(selectedCountry.name)", systemImage: "magnifyingglass")
            } description: {
                // News is English-only for now, so English words are what will match.
                Text("Search English-language headlines from \(selectedCountry.name).")
            }
            .padding(.top, EvenfoldTheme.gapHuge)

        case .searching:
            LoadingRowsView()

        case .noResults:
            ContentUnavailableView.search(text: searchText)
                .padding(.top, EvenfoldTheme.gapHuge)

        case .error(let message):
            ContentUnavailableView {
                Label("Something Went Wrong", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") {
                    Task { await viewModel.search(searchText, countryCode: selectedCountryCode) }
                }
                .buttonStyle(.glass)
            }
            .padding(.top, EvenfoldTheme.gapHuge)

        case .results(let articles):
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                GroupLabel("^[\(articles.count) story](inflect: true) in \(selectedCountry.name)")
                CardGroup {
                    ForEach(articles) { article in
                        NavigationLink(value: article) {
                            StoryRow(headline: article.title, meta: article.metaLine(), imageURL: article.imageURL)
                        }
                        .buttonStyle(.evenfoldRow)
                    }
                }
            }
        }
    }
}

#Preview("Search") {
    SearchView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
