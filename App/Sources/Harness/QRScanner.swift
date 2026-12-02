import AVFoundation
import SwiftUI
import UIKit

/// Camera preview that reports the first QR code it reads (spec 3.2: "the phone only scans or pastes"). It reads text and
/// nothing else: no network, no pairing. The caller decides what the text means. The camera permission is the app's existing one.
struct QRScannerView: UIViewRepresentable {
    let onCode: (String) -> Void
    let onUnavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode, onUnavailable: onUnavailable) }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        context.coordinator.start(on: v)
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) { coordinator.stop() }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
        let onCode: (String) -> Void
        let onUnavailable: () -> Void
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "chat.anet.hi.qrscan")
        private var done = false

        init(onCode: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) { self.onCode = onCode; self.onUnavailable = onUnavailable }

        @MainActor func start(on view: PreviewView) {
            view.preview.videoGravity = .resizeAspectFill
            view.preview.session = session
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: configure()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [self] ok in
                    DispatchQueue.main.async { if ok { self.configure() } else { self.onUnavailable() } }
                }
            default: onUnavailable()
            }
        }

        @MainActor private func configure() {
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { onUnavailable(); return }
            session.beginConfiguration()
            if session.canAddInput(input) { session.addInput(input) }
            let out = AVCaptureMetadataOutput()
            if session.canAddOutput(out) {
                session.addOutput(out)
                out.setMetadataObjectsDelegate(self, queue: .main)
                if out.availableMetadataObjectTypes.contains(.qr) { out.metadataObjectTypes = [.qr] }
            }
            session.commitConfiguration()
            queue.async { [session] in session.startRunning() }
        }

        func stop() { queue.async { [session] in if session.isRunning { session.stopRunning() } } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, !text.isEmpty else { return }
            done = true
            stop()
            onCode(text)
        }
    }
}
