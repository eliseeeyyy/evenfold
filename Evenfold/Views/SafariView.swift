import SwiftUI

#if os(iOS) || os(visionOS)
import SafariServices

/// Shows a web page inside the app using Safari (SFSafariViewController).
/// SwiftUI doesn't have this built in, so we wrap the UIKit version.
/// Articles open in Reader mode when the page supports it (just the text and photos,
/// without ads or menus), with dark bars and white buttons to match Evenfold.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        // Open straight into Reader mode if the page has an article Safari can tidy up.
        configuration.entersReaderIfAvailable = true

        let controller = SFSafariViewController(url: url, configuration: configuration)
        // Dark bars with white buttons, to match Evenfold. (Since iOS 26, setting the bar and button
        // colours directly is deprecated because it fights the system's glass bars; using Safari's
        // own dark appearance gives the same black-and-white look.)
        controller.overrideUserInterfaceStyle = .dark
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onDone: { dismiss() })
    }

    /// Listens for the "Done" button in Safari and closes the screen.
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDone: () -> Void

        init(onDone: @escaping () -> Void) {
            self.onDone = onDone
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onDone()
        }
    }
}
#endif
