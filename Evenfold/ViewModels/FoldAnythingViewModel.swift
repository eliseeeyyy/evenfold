import SwiftUI
import PhotosUI

/// Runs the "Fold anything" sheet: choose how to add text, check and edit it,
/// fold it, then show the result.
@Observable
final class FoldAnythingViewModel {

    /// The four screens of the sheet, in order.
    enum Step: Equatable {
        /// Scan, Photo or Paste.
        case choose
        /// The text, ready to check and edit before folding.
        case edit
        /// Apple Intelligence is working.
        case folding
        /// The finished Fold.
        case result(FoldStory)
    }

    var step: Step = .choose
    /// The text to fold. The person can edit it on the `.edit` screen.
    var text = ""
    /// A friendly message when something went wrong (shown on the current screen).
    var errorMessage: String?
    /// True when the text didn't look like news, to show a special message.
    var isNotNews = false
    /// What Apple Intelligence is doing right now, e.g. "Looking for other coverage…".
    var progressMessage = ""
    /// True while text is being read from a photo.
    var isReadingPhoto = false
    /// True once the person tapped Save.
    var isSaved = false

    // "Highlights" (fact vs opinion)
    /// The folded text cut into sentences and the gaps between them.
    var segments: [TextSegment] = []
    /// Each sentence's label, by sentence number. Fills in batch by batch.
    var sentenceLabels: [Int: SentenceLabel] = [:]
    /// True while Apple Intelligence is labelling sentences.
    var isHighlighting = false
    /// The exact text that was folded (the first 2,500 characters), so Highlights shows the same text.
    private var foldedText = ""

    /// How many characters will actually be folded (the rest is ignored).
    var usedCharacterCount: Int {
        min(text.count, TextFolder.maxCharacters)
    }

    // MARK: - Adding text

    /// Moves to the edit screen with this text (from the camera, a photo, pasting or sharing).
    func useText(_ newText: String) {
        text = newText
        errorMessage = nil
        isNotNews = false
        step = .edit
    }

    /// Reads the text in a photo the person picked.
    func readPhoto(_ item: PhotosPickerItem) async {
        isReadingPhoto = true
        errorMessage = nil
        defer { isReadingPhoto = false }

        do {
            // The photo's file data. `nil` means it couldn't be loaded.
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw TextRecognitionError.couldNotRead
            }
            useText(try await TextRecognizer.text(in: data))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Adds whatever text is on the clipboard (iOS asks the person first).
    func pasteFromClipboard() {
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else {
            errorMessage = String(localized: "There's no text on the clipboard. Copy some text first, then tap Paste.")
            return
        }
        text = text.isEmpty ? pasted : text + "\n" + pasted
        errorMessage = nil
    }

    // MARK: - Folding

    /// Folds the text. On failure, goes back to the edit screen with a friendly message.
    func fold(fallbackCountry: Country) async {
        errorMessage = nil
        isNotNews = false
        isSaved = false
        progressMessage = String(localized: "Reading your text…")
        foldedText = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(TextFolder.maxCharacters))
        segments = []
        sentenceLabels = [:]
        step = .folding

        do {
            let story = try await TextFolder().fold(text, fallbackCountry: fallbackCountry) { message in
                self.progressMessage = message
            }
            step = .result(story)
        } catch TextFoldError.notNews {
            isNotNews = true
            step = .edit
        } catch {
            errorMessage = error.localizedDescription
            step = .edit
        }
    }

    // MARK: - Result

    /// Saves the Fold on this device. Nothing is stored until this is tapped.
    func save(_ story: FoldStory) {
        FoldCache().save(story, articleIDs: [])
        isSaved = true
    }

    /// Labels each sentence of the folded text as fact, opinion, claim or neutral.
    /// Runs once per Fold, after the Fold is shown. Batches that fail stay unhighlighted.
    func highlight() async {
        guard segments.isEmpty, !foldedText.isEmpty else { return }
        segments = SentenceLabeler.segments(in: foldedText)
        isHighlighting = true
        await SentenceLabeler().label(segments) { newLabels in
            sentenceLabels.merge(newLabels) { _, new in new }
        }
        isHighlighting = false
    }

    /// Back to the start, clearing the text.
    func startOver() {
        text = ""
        errorMessage = nil
        isNotNews = false
        isSaved = false
        foldedText = ""
        segments = []
        sentenceLabels = [:]
        step = .choose
    }
}
