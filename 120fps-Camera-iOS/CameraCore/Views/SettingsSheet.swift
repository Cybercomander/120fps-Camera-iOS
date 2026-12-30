import SwiftUI

/// Ajustes que se cambian pocas veces, agrupados como en Ajustes → Cámara.
struct SettingsSheet: View {
    let model: CameraModel
    let isLocked: Bool
    @State private var showsLocationHelp = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Foto") {
                    Picker("Formato", selection: binding(\.jpeg)) {
                        Text("HEIF").tag(false)
                        Text("JPEG").tag(true)
                    }
                    toggle("Corrección de lente", \.lensCorrection, "Endereza los bordes en .5× y en la cámara frontal.")
                    toggle("Disparo rápido", \.fastShooting, "Baja un poco la calidad si tomas varias fotos seguidas.")
                    toggle("Leer códigos QR", \.scansQR, "Muestra el sitio y lo abre solo si lo tocas.")
                }
                Section("Video") {
                    Picker("Sonido", selection: binding(\.audio)) { ForEach(AudioMode.allCases, id: \.self) { Text($0.title) } }
                    toggle("Reducción de viento", \.windReduction, "No funciona con sonido mono.")
                        .disabled(model.configuration.audio == .mono)
                    toggle("Zoom de audio", \.audioZoom, "Acerca el sonido al hacer zoom. No funciona con sonido mono.")
                        .disabled(model.configuration.audio == .mono)
                    toggle("Estabilización mejorada", \.enhancedStabilization, "Recorta un poco la imagen. Con Acción encendida se usa Acción.")
                        .disabled(model.configuration.action)
                    toggle("Bloquear balance de blancos", \.lockWhiteBalance, "Conserva los colores mientras grabas.")
                    toggle("Fps automáticos", \.autoFPS, "Baja los fps con poca luz. Funciona en 30 y 60 fps.")
                }
                Section("General") {
                    toggle("Cuadrícula", \.grid, "Divide la imagen en tercios.")
                    toggle("Nivel", \.level, "La línea se pone amarilla cuando el iPhone está derecho.")
                    toggle("Cámara frontal en espejo", \.mirrorFront, "Guarda la imagen como se ve en pantalla.")
                    toggle("Aviso de lente sucio", \.smudgeHints, "Revisa el lente cada minuto.")
                    if !isLocked {
                        Toggle(isOn: Binding(get: { model.configuration.location }, set: { isOn in
                            Task { showsLocationHelp = await !model.setLocation(isOn) && isOn }
                        })) {
                            Text("Ubicación")
                            Text("Agrega el lugar a tus fotos y videos.")
                        }
                    }
                }
            }
            .alert("Permite la ubicación en Ajustes", isPresented: $showsLocationHelp) {
                Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Cancelar", role: .cancel) {}
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
        }
        .tint(CameraTheme.accent)
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<CameraConfiguration, Bool> & Sendable, _ note: String) -> some View {
        Toggle(isOn: binding(key)) {
            Text(title)
            Text(note)
        }
    }

    private func binding<Value>(_ key: WritableKeyPath<CameraConfiguration, Value> & Sendable) -> Binding<Value> {
        Binding(get: { model.configuration[keyPath: key] }, set: { value in model.update { $0[keyPath: key] = value } })
    }
}
