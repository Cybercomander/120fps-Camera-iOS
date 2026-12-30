import AVKit
import SwiftUI

/// Reproduce el último clip y muestra su frecuencia real medida.
struct ClipReviewView: View {
    let model: CameraModel
    @State private var confirmsDiscard = false
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let photo = model.lastPhoto {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: .infinity).accessibilityLabel("Última foto")
                } else if let player {
                    VideoPlayer(player: player)
                } else {
                    ContentUnavailableView("Aún no hay videos", systemImage: "video", description: Text("Graba con el botón rojo."))
                }
                if model.lastPhoto == nil, let report = model.report {
                    Text("\(report.width) × \(report.height) · \(report.codec) · \(report.effectiveFPS, specifier: "%.2f") fps · \(report.droppedFrames) perdidos")
                        .font(.footnote).monospacedDigit()
                }
                if model.pendingCount > 0 {
                    Button("Reintentar guardar \(model.pendingCount) en Fotos") { Task { await model.retryPending() } }
                        .buttonStyle(.glassProminent).disabled(model.isSaving)
                    Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    Button("Descartar", role: .destructive) { confirmsDiscard = true }
                        .disabled(model.isSaving)
                        .confirmationDialog("Se borrarán \(model.pendingCount) videos o fotos que no están en Fotos. No se puede deshacer.",
                                            isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Borrar", role: .destructive) { model.discardPending() }
                        }
                }
            }
            .padding(.bottom)
            // Reintentar pendientes reemplaza el clip sin cambiar su dirección.
            .task(id: "\(model.lastClip?.path ?? "") \(model.pendingCount)") {
                player = model.lastClip.map { AVPlayer(url: $0) }
                if let clip = model.lastClip { player?.defaultRate = await RecordingMetadata.playbackRate(of: clip) }
            }
            .toolbar { Button("Listo") { dismiss() } }
        }
    }
}
