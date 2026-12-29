#if DEBUG
import SwiftUI

/// Pantalla de diagnóstico que se abre con el argumento `-probe`.
struct ProbeView: View {
    @State private var probe = FormatProbe()
    @State private var status = "Apunta a algo en movimiento y toca Medir"
    @State private var isRunning = false

    var body: some View {
        ZStack {
            CameraPreview(session: probe.session).ignoresSafeArea()
            VStack(spacing: 16) {
                Text(status)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding()
                    .glassEffect()
                Spacer()
                Button("Medir") {
                    isRunning = true
                    Task {
                        await probe.run { message in Task { @MainActor in status = message } }
                        isRunning = false
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(isRunning)
            }
            .padding()
        }
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            if await probe.requestPermissions() {
                await probe.prepare()
            } else {
                status = "Falta el permiso de cámara en Ajustes"
            }
        }
    }
}
#endif
