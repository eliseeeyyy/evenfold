import Foundation

/// Where one headline is in the folding process.
/// Shared by the Today screen and the Following feed.
/// `Equatable` lets screens animate whenever a state changes.
enum FoldState: Equatable {
    /// Not folded yet. Tapping it starts folding.
    case notFolded
    /// Apple Intelligence is working on it (nothing to show yet).
    case folding
    /// Apple Intelligence is writing it: show what's been written so far.
    case streaming(FoldPreview)
    /// Done: show the Fold card.
    case folded(FoldStory)
    /// It couldn't be folded; the message says why.
    case failed(String)
}
