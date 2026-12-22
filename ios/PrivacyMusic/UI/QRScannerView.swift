import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Reads the pairing code off the computer's screen. The camera runs only while this sheet is open, and nothing
/// it sees is kept.
struct QRScannerView: View {
    let found: (LinkQR) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera: Camera = .asking
    @State private var otherCode = false
    @State private var done = false

    private enum Camera { case asking, ready, unavailable }

    var body: some View {
        NavigationStack {
            Group {
                switch camera {
                case .asking: PhoneLoading(rows: 2)
                case .ready:
                    QRCamera(read: read).ignoresSafeArea(edges: .bottom)
                case .unavailable:
                    PhoneEmptyState(T("Камера недоступна"), symbol: "camera",
                                    message: T("Дозвольте камеру в Параметрах iPhone або введіть адресу комп'ютера."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if otherCode {
                    Text(T("Це не код Privacy Music")).font(.footnote)
                        .padding(PD.gap).background(.regularMaterial, in: Capsule())
                        .padding(.bottom, PD.margin)
                }
            }
            .navigationTitle(T("Сканувати QR")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(T("Скасувати")) { dismiss() } }
            }
        }
        .task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            camera = allowed && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
                ? .ready : .unavailable
        }
    }

    private func read(_ text: String) {
        guard !done else { return }
        guard let code = LinkQR(text) else { otherCode = true; return }
        done = true
        dismiss()
        found(code)
    }
}

private struct QRCamera: UIViewControllerRepresentable {
    let read: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(read: read) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let read: (String) -> Void
        init(read: @escaping (String) -> Void) { self.read = read }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let text = code.payloadStringValue { read(text) }
            }
        }
    }
}
