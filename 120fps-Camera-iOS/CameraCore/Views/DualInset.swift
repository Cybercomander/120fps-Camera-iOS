import SwiftUI

/// Recuadro de la cámara frontal sobre la vista previa. Se arrastra a cualquier esquina; usa la misma geometría que el video.
struct DualInset: View {
    let model: CameraModel
    @State private var drag = CGSize.zero

    var body: some View {
        let canvas = CameraTheme.preview.size
        let layout = PiPLayout(canvas: canvas, corner: model.configuration.pipCorner)
        let inset = layout.inset
        content
            .frame(width: inset.width, height: inset.height)
            .clipShape(.rect(cornerRadius: layout.cornerRadius))
            .contentShape(.rect)
            .position(x: inset.midX, y: inset.midY)
            .offset(drag)
            .gesture(DragGesture()
                .onChanged { drag = $0.translation }
                .onEnded { value in
                    let end = CGPoint(x: inset.midX + value.translation.width, y: inset.midY + value.translation.height)
                    withAnimation(.snappy) {
                        model.setCorner(PiPLayout.corner(nearest: end, in: canvas))
                        drag = .zero
                    }
                })
            .accessibilityElement()
            .accessibilityLabel("Cámara frontal")
            .accessibilityHint("Arrastra para cambiarla de esquina.")
            .accessibilityActions {
                ForEach(PiPCorner.allCases, id: \.self) { corner in
                    Button("Mover \(corner.title)") { model.setCorner(corner) }
                }
            }
    }

    @ViewBuilder private var content: some View {
        #if targetEnvironment(simulator)
        Color.gray.overlay { Image(systemName: "person.fill").font(.largeTitle) }
        #else
        CameraPreview(layer: model.dualService.frontLayer)
        #endif
    }
}

private extension PiPCorner {
    var title: String {
        switch self {
        case .topLeading: "arriba a la izquierda"
        case .topTrailing: "arriba a la derecha"
        case .bottomLeading: "abajo a la izquierda"
        case .bottomTrailing: "abajo a la derecha"
        }
    }
}
