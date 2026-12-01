import SwiftUI
import PhotosUI
import SwiftData

/// Asks Fold anything to open with text already in it (e.g. text shared from another app).
struct FoldAnythingRequest: Identifiable {
    let id = UUID()
    var text: String? = nil
}

/// The Fold anything tab: scan, pick a photo of, or paste any news text and see it as a Fold.
/// Four steps: choose how to add text, check it, fold it, then the result.
struct FoldAnythingView: View {
    /// Text shared from another app, waiting to be used. Cleared once it's in the editor.
    @Binding var request: FoldAnythingRequest?

    @State private var model = FoldAnythingViewModel()
    /// The photo the person picked, if any.
    @State private var photoItem: PhotosPickerItem?
    @State private var showScanner = false
    /// The picture made for "Share as Image".
    @State private var shareImage: Image?
    /// Which part of the result is showing: the Fold, or the fact/opinion highlights.
    @State private var resultTab: ResultTab = .fold

    /// The two parts of the result screen.
    private enum ResultTab: Hashable {
        case fold, highlights
    }

    /// Used when the text doesn't say which country it's about.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code
    @Environment(\.displayScale) private var displayScale
    /// Light or dark, so the share picture matches what's on screen.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                    switch model.step {
                    case .choose: chooseScreen
                    case .edit: editScreen
                    case .folding: foldingScreen
                    case .result(let story): resultScreen(story)
                    }
                }
                .padding(.horizontal, EvenfoldTheme.screenPadding)
                .padding(.bottom, EvenfoldTheme.gapHuge)
            }
            .evenfoldScreen()
            .navigationTitle("Fold Anything")
            .scrollDismissesKeyboard(.interactively)
            // Smoothly swap between the steps.
            .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: model.step)
            .fullScreenCover(isPresented: $showScanner) {
                TextScannerView { scanned in
                    model.useText(scanned)
                }
            }
            // Read the text as soon as a photo is picked.
            .onChange(of: photoItem) {
                guard let photoItem else { return }
                Task {
                    await model.readPhoto(photoItem)
                    self.photoItem = nil
                }
            }
            // Text shared from another app goes straight into the editor.
            .onChange(of: request?.id, initial: true) {
                guard let text = request?.text else { return }
                model.useText(text)
                request = nil
            }
        }
    }

    // MARK: - 1. Choose: Scan, Photo or Paste

    private var chooseScreen: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            Text("Scan, choose or paste any news text to see the facts and two ways of seeing it.")
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .padding(.bottom, EvenfoldTheme.gapSmall)

            Button {
                startScanning()
            } label: {
                OptionCard(symbol: "camera.viewfinder", title: "Scan", subtitle: "Point the camera at a newspaper, poster or screen")
            }
            .buttonStyle(.evenfoldCard)

            PhotosPicker(selection: $photoItem, matching: .images) {
                OptionCard(symbol: "photo.on.rectangle", title: "Photo", subtitle: "Choose a photo or screenshot")
            }
            .buttonStyle(.evenfoldCard)

            Button {
                model.useText("")
            } label: {
                OptionCard(symbol: "doc.on.clipboard", title: "Paste", subtitle: "Paste or type the text")
            }
            .buttonStyle(.evenfoldCard)

            if model.isReadingPhoto {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    ProgressView()
                    Text("Reading the text in your photo…")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }
                .padding(.top, EvenfoldTheme.gapSmall)
            }

            errorLabel

            privacyNote
                .padding(.top, EvenfoldTheme.gapSmall)
        }
    }

    /// Checks the camera can be used, then opens the scanner (or explains why not).
    private func startScanning() {
        Task {
            if let reason = await TextScannerView.unavailableReason() {
                model.errorMessage = reason
            } else {
                model.errorMessage = nil
                showScanner = true
            }
        }
    }

    // MARK: - 2. Edit: check the text before folding

    private var editScreen: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            GroupLabel("Your text")

            // The text box. Shows what was scanned, read or shared, and can be edited.
            TextEditor(text: $model.text)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 220)
                .evenfoldCard(padding: EvenfoldTheme.gapMedium)
                .accessibilityLabel("Your text")

            HStack {
                Button {
                    model.pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.glass)

                Spacer()

                // e.g. "1,240 / 2,500"
                Text(verbatim: "\(model.usedCharacterCount.formatted()) / \(TextFolder.maxCharacters.formatted())")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .monospacedDigit()
                    .accessibilityLabel("\(model.usedCharacterCount) of \(TextFolder.maxCharacters) characters")
            }

            if model.text.count > TextFolder.maxCharacters {
                Text("Only the first 2,500 characters will be folded.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }

            if model.isNotNews {
                notNewsMessage
            }

            errorLabel

            Button {
                Task {
                    await model.fold(fallbackCountry: Country.with(code: selectedCountryCode))
                }
            } label: {
                Label("Fold It", systemImage: "rectangle.split.2x1")
            }
            .buttonStyle(.evenfoldPrimary)
            .disabled(model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.top, EvenfoldTheme.gapSmall)

            Button("Start Over") {
                model.startOver()
            }
            .font(EvenfoldTheme.Fonts.body)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)

            privacyNote
        }
    }

    /// The friendly message for text that isn't news (e.g. a shopping list).
    private var notNewsMessage: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            Label("This doesn't look like a news story.", systemImage: "newspaper")
                .font(EvenfoldTheme.Fonts.rowTitle)
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Text("Evenfold folds news and current affairs. Try an article, a headline, or a post about a news story.")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .evenfoldCard()
    }

    // MARK: - 3. Folding

    private var foldingScreen: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            FoldingPlaceholder()
            Text(model.progressMessage)
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .frame(maxWidth: .infinity)
                .contentTransition(.opacity)
        }
    }

    // MARK: - 4. Result

    private func resultScreen(_ story: FoldStory) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Label("Folded from your text", systemImage: "text.viewfinder")
                    .evenfoldSectionLabel()
                Text(story.headline)
                    .font(EvenfoldTheme.Fonts.detailTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // "Fold" | "Highlights"
            Picker("View", selection: $resultTab) {
                Text("Fold").tag(ResultTab.fold)
                Text("Highlights").tag(ResultTab.highlights)
            }
            .pickerStyle(.segmented)

            if resultTab == .fold {
                foldResult(story)
            } else {
                HighlightsView(
                    segments: model.segments,
                    labels: model.sentenceLabels,
                    isLabelling: model.isHighlighting
                )
            }
        }
        // Make the share picture, then label the sentences, once the Fold is ready.
        .task(id: story.id) {
            shareImage = makeShareImage(for: story)
            await model.highlight()
        }
    }

    /// The Fold itself, with Save and Share.
    private func foldResult(_ story: FoldStory) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
            // Say clearly when the second side isn't based on real outlets.
            if story.isAIOnlyPerspective {
                Text("No other coverage was found, so the second side is a general perspective written by Apple Intelligence.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            FoldBody(story: story, showsDeepDive: false)

            // Save and Share, as glass buttons side by side.
            GlassEffectContainer {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    // Saving also keeps the Fold on the device (nothing is stored until then).
                    SaveButton(article: nil, story: story) {
                        model.save(story)
                    }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.glass)

                    if let shareImage {
                        ShareLink(item: shareImage, preview: SharePreview(story.headline, image: shareImage)) {
                            Label("Share as Image", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .controlSize(.large)
            }

            Button("Fold Something Else") {
                shareImage = nil
                resultTab = .fold
                model.startOver()
            }
            .font(EvenfoldTheme.Fonts.body)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)

            Text("Summarised on-device by Apple Intelligence · Check sources")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    /// Draws the Fold as a picture, in the current light or dark look.
    private func makeShareImage(for story: FoldStory) -> Image? {
        let renderer = ImageRenderer(
            content: FoldShareCard(story: story)
                .frame(width: 390)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = displayScale
        guard let picture = renderer.uiImage else { return nil }
        return Image(uiImage: picture)
    }

    // MARK: - Small pieces

    @ViewBuilder
    private var errorLabel: some View {
        if let message = model.errorMessage {
            Label(message, systemImage: "info.circle")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Reminds people that their text stays on the iPhone.
    private var privacyNote: some View {
        Label("Read and folded on your iPhone. Your text isn't saved unless you tap Save.", systemImage: "lock")
            .font(EvenfoldTheme.Fonts.note)
            .foregroundStyle(EvenfoldTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One of the three large choices: a symbol, a title and a one-line description.
private struct OptionCard: View {
    let symbol: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: EvenfoldTheme.screenPadding) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .frame(width: 48, height: 48)
                .background(EvenfoldTheme.cardInner, in: EvenfoldTheme.innerShape)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                Text(title)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                Text(subtitle)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, EvenfoldTheme.gapSmall)
        .evenfoldCard()
        .contentShape(EvenfoldTheme.cardShape)
        .accessibilityElement(children: .combine)
    }
}

/// A still picture of a Fold for "Share as Image": headline, facts and both sides.
/// (No glass or buttons, since those don't belong in a picture.)
private struct FoldShareCard: View {
    let story: FoldStory

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.screenPadding) {
            HStack(spacing: EvenfoldTheme.gapSmall) {
                EvenfoldMark(size: 16)
                Text("Folded from your text")
                    .evenfoldSectionLabel()
            }

            Text(story.headline)
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Text("What everyone agrees on")
                    .evenfoldSectionLabel()
                ForEach(Array(story.facts.enumerated()), id: \.offset) { index, fact in
                    Text(verbatim: "\(index + 1)  \(fact)")
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                }
            }

            sideBox(symbol: "circle.fill", side: story.leftSide, title: FoldSideChoice.left.title, color: EvenfoldTheme.foldLeft)
            sideBox(symbol: "circle", side: story.rightSide, title: FoldSideChoice.right.title, color: EvenfoldTheme.foldRight)

            Text("Evenfold · Summarised on-device · Check sources")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
        }
        .padding(EvenfoldTheme.cardPadding)
        .background(EvenfoldTheme.background)
    }

    private func sideBox(symbol: String, side: FoldSide, title: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Label("\(title) · \(side.label)", systemImage: symbol)
                .imageScale(.small)
                .evenfoldSectionLabel()
            Text(side.summary)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
        }
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color, in: EvenfoldTheme.innerShape)
    }
}

#Preview("Fold anything") {
    FoldAnythingView(request: .constant(nil))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold anything · editing") {
    FoldAnythingView(request: .constant(FoldAnythingRequest(text: "The federal cabinet approved a plan on Tuesday requiring all public buildings to replace gas boilers by 2030.")))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
