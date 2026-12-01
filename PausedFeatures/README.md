# Paused features

These files are **not built** into the app. They're kept here so the features can come back later.

| File | What it was for |
|---|---|
| `EuropeView.swift`, `EuropeViewModel.swift`, `EuropeCoverageService.swift` | "How Europe sees it": the same story covered in other European countries |
| `ArticleTranslations.swift` | Translating headlines and descriptions with Apple's Translation framework (`.translatesArticles(...)`) |
| `ReadingLanguage.swift` | The "Reading Language" setting |
| `LanguageDetector.swift` | Detects which language a headline is in (used by translation and Europe) |
| `RSSFeeds-AllLanguages.swift` | The backup RSS feed list including non-English outlets (Germany, France, Italy…) |

## To bring a feature back
1. Drag the file(s) back into the matching folder in Xcode (Models, Services, ViewModels or Views).
2. Build, and fix the places Xcode points out (e.g. re-add the "How Europe sees it" button in `FoldCardView`).

## Note for "How Europe sees it"
`EuropeCoverageService.swift` calls `StoryGrouper.nameWords(in:)`, which was removed from the app
when story matching was rewritten. When bringing Europe back, copy `nameWords` back into
`StoryGrouper` (it picks up to two capitalised names from a headline, skipping country names).
