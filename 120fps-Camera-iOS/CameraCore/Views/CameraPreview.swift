import AVFoundation
import SwiftUI

/// Adaptador de `AVCaptureVideoPreviewLayer` a SwiftUI. Informa el punto tocado; mantener presionado pide bloqueo.
struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    var onFocus: ((_ device: CGPoint, _ view: CGPoint, _ locked: Bool) -> Void)?

    final class PreviewView: UIView {
        var onFocus: ((CGPoint, CGPoint, Bool) -> Void)?
        private(set) var previewLayer: AVCaptureVideoPreviewLayer?

        func show(_ next: AVCaptureVideoPreviewLayer) {
            guard next !== previewLayer else { return }
            previewLayer?.removeFromSuperlayer()
            previewLayer = next
            next.videoGravity = .resizeAspectFill
            layer.addSublayer(next)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer?.frame = bounds
            CATransaction.commit()
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) { report(gesture, locked: false) }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { report(gesture, locked: true) }
        }

        private func report(_ gesture: UIGestureRecognizer, locked: Bool) {
            guard let previewLayer else { return }
            let point = gesture.location(in: self)
            onFocus?(previewLayer.captureDevicePointConverted(fromLayerPoint: point), point, locked)
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewView.tapped)))
        view.addGestureRecognizer(UILongPressGestureRecognizer(target: view, action: #selector(PreviewView.held)))
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.onFocus = onFocus
        view.isUserInteractionEnabled = onFocus != nil
        view.show(layer)
    }
}
