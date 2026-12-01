import UIKit
import Social
import UniformTypeIdentifiers

/// The "Evenfold" option in the share sheet of other apps (Safari, X, Instagram…).
///
/// It shows the shared text in an editable box. Tapping Send puts the text in the
/// storage Evenfold and this extension share (the App Group). The next time Evenfold
/// opens, it picks the text up and opens "Fold anything" with it.
///
/// Nothing is folded here: extensions have little memory, and Apple Intelligence runs in the app.
class ShareViewController: SLComposeServiceViewController {

    // Keep these the same as `SharedInbox` in the main app.
    private let appGroupID = "group.EvenFold.shared"
    private let textKey = "pendingSharedText"

    /// The article text from a shared Safari page, if there is one.
    private var pageText: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Evenfold"
        placeholder = String(localized: "Text to fold")
        loadSharedContent()
    }

    override func presentationAnimationDidFinish() {
        super.presentationAnimationDidFinish()
        // "Send" says what happens better than the standard "Post".
        navigationController?.navigationBar.topItem?.rightBarButtonItem?.title = String(localized: "Send")
    }

    override func isContentValid() -> Bool {
        // Only allow Send when there's some text.
        !textToSend.isEmpty
    }

    override func didSelectPost() {
        // Save the text for the app. It's removed as soon as the app picks it up.
        UserDefaults(suiteName: appGroupID)?.set(textToSend, forKey: textKey)

        // Let the person know what happens next, then close.
        let alert = UIAlertController(
            title: String(localized: "Sent to Evenfold"),
            message: String(localized: "Open Evenfold to see it folded."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
        })
        present(alert, animated: true)
    }

    override func configurationItems() -> [Any]! {
        []
    }

    // MARK: - Reading what was shared

    /// The text box (which the person may have edited), plus the article text from Safari.
    /// Only the first 2,500 characters are folded, so a little more than that is kept.
    private var textToSend: String {
        let typed = contentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [typed, pageText ?? ""].filter { !$0.isEmpty }
        return String(parts.joined(separator: "\n\n").prefix(3_000))
    }

    /// Looks through what was shared for Safari's page text, or plain text if the box is empty.
    private func loadSharedContent() {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                // A Safari page: the results of GetPageText.js, sent as a small property list.
                _ = provider.loadDataRepresentation(for: .propertyList) { [weak self] data, _ in
                    let plist = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
                    let results = plist?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any]
                    let text = (results?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    DispatchQueue.main.async {
                        self?.pageText = text
                        self?.validateContent()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                // Plain text, e.g. selected text or a post. Usually it's already in the box.
                _ = provider.loadObject(ofClass: String.self) { [weak self] text, _ in
                    DispatchQueue.main.async {
                        guard let self, let text, self.contentText.isEmpty else { return }
                        self.textView.text = text
                        self.validateContent()
                    }
                }
            }
        }
    }
}
