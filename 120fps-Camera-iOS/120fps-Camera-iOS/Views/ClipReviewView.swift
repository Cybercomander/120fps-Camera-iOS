import AVKit
import SwiftUI

/// Reproduce el último clip y muestra su frecuencia real medida.
struct ClipReviewView: View {
    let model: CameraModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let url = model.lastClip {
                    VideoPlayer(player: AVPlayer(url: url))
                } else {
                    ContentUnavailableView("Aún no hay videos", systemImage: "video", description: Text("Graba con el botón rojo."))
                }
                if let report = model.report {
                    Text("\(report.width) × \(report.height) · \(report.codec) · \(report.effectiveFPS, specifier: "%.2f") fps · \(report.droppedFrames) perdidos")
                        .font(.footnote).monospacedDigit()
                }
                if model.pendingCount > 0 {
                    Button("Reintentar guardar \(model.pendingCount) en Fotos") { Task { await model.retryPending() } }
                        .buttonStyle(.glassProminent)
                    Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                }
            }
            .padding(.bottom)
            .toolbar { Button("Listo") { dismiss() } }
        }
    }
}
