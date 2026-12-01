import Foundation
import Vision

/// Reads the printed text in a photo or screenshot, on this iPhone, with the Vision framework.
nonisolated enum TextRecognizer {

    /// Returns all the text Vision finds in the image, line by line.
    /// `@concurrent` runs it away from the main thread, so the screen doesn't freeze.
    @concurrent
    static func text(in imageData: Data) async throws -> String {
        // "Accurate" is slower than "fast" but much better with small newspaper print.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(data: imageData)
        do {
            try handler.perform([request])
        } catch {
            // Usually means the file isn't an image Vision can open.
            throw TextRecognitionError.couldNotRead
        }

        // Each "observation" is one line of text. Take its best guess.
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n")

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TextRecognitionError.noTextFound
        }
        return text
    }
}

/// Things that can go wrong reading a photo, with friendly messages.
nonisolated enum TextRecognitionError: LocalizedError {
    case noTextFound
    case couldNotRead

    var errorDescription: String? {
        switch self {
        case .noTextFound:
            String(localized: "No text was found in this image. Try a sharper photo or a screenshot of the article.")
        case .couldNotRead:
            String(localized: "This image couldn't be opened. Try a different photo or screenshot.")
        }
    }
}
