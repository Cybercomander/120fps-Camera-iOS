import AVKit
import SwiftUI

/// Reproduce el último clip y muestra su frecuencia real medida.
struct ClipReviewView: View {
    let model: CameraModel
    @State private var confirmsDiscard = false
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
                    Button("Descartar", role: .destructive) { confirmsDiscard = true }
                        .confirmationDialog("Se borrarán \(model.pendingCount) videos que no están en Fotos. No se puede deshacer.",
                                            isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Borrar", role: .destructive) { model.discardPending() }
                        }
                }
            }
            .padding(.bottom)
            .toolbar { Button("Listo") { dismiss() } }
        }
    }
}
