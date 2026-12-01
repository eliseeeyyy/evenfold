import SwiftUI
import VisionKit
import AVFoundation

/// Full-screen camera that reads printed text live (a newspaper, a poster, another screen).
/// Recognised text is highlighted; tapping "Use Text" sends it to the editor.
struct TextScannerView: View {
    /// Called with everything the camera can currently read.
    let onUse: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    /// Everything the camera can currently read, top to bottom.
    @State private var scannedText = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            LiveTextScanner(scannedText: $scannedText)
                .ignoresSafeArea()

            // Floating Liquid Glass controls over the camera.
            GlassEffectContainer {
                HStack(spacing: EvenfoldTheme.gapMedium) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .buttonStyle(.glass)

                    Button {
                        onUse(scannedText)
                        dismiss()
                    } label: {
                        Label("Use Text", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(EvenfoldTheme.buttonPrimary)
                    .foregroundStyle(EvenfoldTheme.buttonPrimaryText)
                    .disabled(scannedText.isEmpty)
                }
                .controlSize(.large)
            }
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapLarge)
        }
        .overlay(alignment: .top) {
            // A short hint until some text has been found.
            if scannedText.isEmpty {
                Text("Point the camera at printed text")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .padding(.horizontal, EvenfoldTheme.screenPadding)
                    .padding(.vertical, EvenfoldTheme.gapSmall)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, EvenfoldTheme.gapLarge)
            }
        }
    }

    /// Why the camera scanner can't be used, or `nil` if it can.
    /// Asks for camera permission the first time.
    static func unavailableReason() async -> String? {
        // `isSupported`: does this device have the hardware (not the Simulator, for example)?
        guard DataScannerViewController.isSupported else {
            return String(localized: "This device can't scan text with the camera. Choose a photo or paste the text instead.")
        }
        // Ask for camera permission if it hasn't been asked yet.
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        // `isAvailable`: has the person allowed the camera, with no restrictions?
        guard DataScannerViewController.isAvailable else {
            return String(localized: "Evenfold needs the camera to scan text. You can allow it in Settings › Evenfold › Camera.")
        }
        return nil
    }
}

/// Wraps VisionKit's `DataScannerViewController` (a UIKit screen) so SwiftUI can show it.
private struct LiveTextScanner: UIViewControllerRepresentable {
    @Binding var scannedText: String

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text()],
            qualityLevel: .accurate,
            recognizesMultipleItems: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        // Start the camera once the scanner is on screen.
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(scannedText: $scannedText)
    }

    /// Hears from the scanner whenever text appears, moves or disappears.
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let scannedText: Binding<String>

        init(scannedText: Binding<String>) {
            self.scannedText = scannedText
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            update(from: allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            update(from: allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            update(from: allItems)
        }

        /// Joins every piece of text on screen, from top to bottom, so it reads in order.
        private func update(from items: [RecognizedItem]) {
            let texts = items
                .sorted { $0.bounds.topLeft.y < $1.bounds.topLeft.y }
                .compactMap { item -> String? in
                    if case .text(let text) = item {
                        return text.transcript
                    }
                    return nil
                }
            scannedText.wrappedValue = texts.joined(separator: "\n")
        }
    }
}
