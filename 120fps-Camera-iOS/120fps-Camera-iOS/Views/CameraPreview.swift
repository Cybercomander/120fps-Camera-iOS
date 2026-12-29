import AVFoundation
import SwiftUI

/// Adaptador de `AVCaptureVideoPreviewLayer` a SwiftUI. Informa el punto tocado; mantener presionado pide bloqueo.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onFocus: (_ device: CGPoint, _ view: CGPoint, _ locked: Bool) -> Void = { _, _, _ in }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onFocus: (CGPoint, CGPoint, Bool) -> Void = { _, _, _ in }

        @objc func tapped(_ gesture: UITapGestureRecognizer) { report(gesture, locked: false) }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { report(gesture, locked: true) }
        }

        private func report(_ gesture: UIGestureRecognizer, locked: Bool) {
            let point = gesture.location(in: self)
            onFocus(previewLayer.captureDevicePointConverted(fromLayerPoint: point), point, locked)
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewView.tapped)))
        view.addGestureRecognizer(UILongPressGestureRecognizer(target: view, action: #selector(PreviewView.held)))
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.onFocus = onFocus }
}
