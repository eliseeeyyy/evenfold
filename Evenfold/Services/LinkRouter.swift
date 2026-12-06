import Foundation
import Observation

/// Where a link from a Lock Screen widget asked the app to go (see `EvenfoldLink`).
///
/// The tab bar receives the link (`onOpenURL`) and switches to Today; Today then opens the
/// Daily Fold as soon as its stories are loaded. This shared object passes the request between them.
@Observable
final class LinkRouter {
    static let shared = LinkRouter()

    /// The Daily Fold a widget asked to open, waiting until Today has its stories. `nil` when there's none.
    var pendingFoldID: String?
}
