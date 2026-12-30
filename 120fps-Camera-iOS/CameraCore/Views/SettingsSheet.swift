import SwiftUI

/// Ajustes que se cambian pocas veces, agrupados como en Ajustes → Cámara.
struct SettingsSheet: View {
    let model: CameraModel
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
                }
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
