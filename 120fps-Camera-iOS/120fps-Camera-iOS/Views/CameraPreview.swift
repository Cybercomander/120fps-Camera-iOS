import AVFoundation
import SwiftUI

/// Adaptador de `AVCaptureVideoPreviewLayer` a SwiftUI. Informa los toques en coordenadas del dispositivo.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onTap: (_ device: CGPoint, _ view: CGPoint) -> Void = { _, _ in }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onTap: (CGPoint, CGPoint) -> Void = { _, _ in }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            onTap(previewLayer.captureDevicePointConverted(fromLayerPoint: point), point)
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewView.tapped)))
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.onTap = onTap }
}
