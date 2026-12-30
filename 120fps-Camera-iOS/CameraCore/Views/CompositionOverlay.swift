import AVFoundation
import SwiftUI

/// Cuadrícula de tercios y nivel sobre la vista previa.
struct CompositionOverlay: View {
    let grid: Bool
    let level: Bool

    var body: some View {
        ZStack {
            if grid { Thirds().stroke(.white.opacity(0.45), lineWidth: 0.5) }
            if level, let tilt = Horizon.shared.tilt {
                let isLevel = abs(tilt) < 1
                Rectangle().fill(isLevel ? CameraTheme.accent : .white).frame(width: 120, height: 1.5)
                    .rotationEffect(.degrees(Horizon.lineDegrees(tilt: tilt, Horizon.shared.turn)))
                    .sensoryFeedback(.alignment, trigger: isLevel) { !$0 && $1 }
                    .accessibilityLabel(isLevel ? "Nivelado" : "Inclinado \(Int(abs(tilt).rounded())) grados")
            }
        }
        .allowsHitTesting(false)
    }

    private struct Thirds: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for part in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: rect.width * part, y: 0)); path.addLine(to: CGPoint(x: rect.width * part, y: rect.height))
                    path.move(to: CGPoint(x: 0, y: rect.height * part)); path.addLine(to: CGPoint(x: rect.width, y: rect.height * part))
                }
            }
        }
    }
}

/// Recuadros de sujetos en CINE: amarillo el enfocado, gris los demás. No reciben toques, para no tapar los gestos
/// de la vista previa, que busca el sujeto bajo el dedo; VoiceOver los activa directamente.
/// Vista aparte para que las actualizaciones por fotograma no redibujen toda la pantalla.
struct SubjectBoxes: View {
    let model: CameraModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.subjects) { subject in
                let area = model.area(of: subject)
                RoundedRectangle(cornerRadius: 4)
                    .stroke(subject.isFocused ? CameraTheme.accent : .white.opacity(0.6), lineWidth: subject.isFocused ? 2 : 1)
                    .frame(width: area.width, height: area.height)
                    .accessibilityElement()
                    .accessibilityLabel(subject.isFocused ? "Sujeto enfocado" : "Enfocar este sujeto")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.track(subject) }
                    .position(x: area.midX, y: area.midY)
            }
        }
        .allowsHitTesting(false)
    }
}
