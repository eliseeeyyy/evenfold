import Foundation
import Observation

/// Writes (or loads) the Deep dive's "Catch up in 60 seconds" and "How the sides have moved".
/// The catch-up streams in sentence by sentence the first time; after that it's saved
/// in the thread and only written again when a new Fold joins.
@Observable
final class DeepDiveViewModel {

    enum Phase: Equatable {
        /// Not started yet.
        case idle
        /// Apple Intelligence is writing the catch-up (`catchUp` fills in as it goes).
        case writing
        /// The catch-up is ready.
        case done
        /// It couldn't be written (e.g. Apple Intelligence isn't available).
        case unavailable
    }

    private(set) var phase: Phase = .idle
    /// The catch-up so far (while streaming), then the finished one.
    private(set) var catchUp = ""
    /// How each side's framing has changed. `nil` hides that line.
    private(set) var sideAShift: String?
    private(set) var sideBShift: String?

    /// How many Folds the current catch-up was written for, so it's rewritten when one joins.
    private var loadedFoldCount = 0
    /// True for preview models, which show sample text and never ask Apple Intelligence.
    private var isPreview = false

    func load(threadID: String, folds: [FoldStory]) async {
        guard !isPreview, folds.count != loadedFoldCount else { return }
        loadedFoldCount = folds.count
        phase = .writing

        // Threads that became Deep dives before titles existed get one now.
        await StoryThreader().nameThreadIfNeeded(threadID)

        let briefing = await StoryThreader().briefing(threadID: threadID, folds: folds) { [weak self] soFar in
            self?.catchUp = soFar
        }

        guard let briefing else {
            // Clear anything half-written that didn't pass the checks.
            catchUp = ""
            phase = .unavailable
            return
        }
        catchUp = briefing.catchUp
        sideAShift = briefing.sideAShift
        sideBShift = briefing.sideBShift
        phase = .done
    }

    // MARK: - Previews

    /// A finished Deep dive, for previews (no Apple Intelligence).
    static func preview(catchUp: String, sideAShift: String?, sideBShift: String?) -> DeepDiveViewModel {
        let model = DeepDiveViewModel()
        model.catchUp = catchUp
        model.sideAShift = sideAShift
        model.sideBShift = sideBShift
        model.phase = .done
        model.isPreview = true
        return model
    }
}
