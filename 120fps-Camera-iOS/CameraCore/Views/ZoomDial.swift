import SwiftUI

/// Dial de zoom en escala logarítmica: cada duplicación ocupa la misma distancia.
struct ZoomDial: View {
    nonisolated static let pointsPerOctave: CGFloat = 110
    private static let radius: CGFloat = 230

    let zoom: Double
    let range: ClosedRange<Double>

    nonisolated static func zoom(from start: Double, dragged points: CGFloat) -> Double {
        start * pow(2, -Double(points / pointsPerOctave))
    }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: Self.radius + 1)
            context.fill(Path(ellipseIn: CGRect(x: center.x - Self.radius, y: 1, width: Self.radius * 2, height: Self.radius * 2)),
                         with: .color(.black.opacity(0.45)))
            func point(_ value: Double, inset: CGFloat) -> CGPoint? {
                let angle = CGFloat(log2(value / zoom)) * Self.pointsPerOctave / Self.radius
                guard abs(angle) < .pi / 2 else { return nil }
                let distance = Self.radius - inset
                return CGPoint(x: center.x + sin(angle) * distance, y: center.y - cos(angle) * distance)
            }
            for step in Int((range.lowerBound * 10).rounded())...Int((range.upperBound * 10).rounded()) {
                let value = Double(step) / 10
                let isMain = [0.5, 1, 2, 3, 4, 5, 6].contains(value)
                guard let start = point(value, inset: 8), let end = point(value, inset: isMain ? 22 : 16) else { continue }
                context.stroke(Path { $0.move(to: start); $0.addLine(to: end) },
                               with: .color(.white.opacity(isMain ? 1 : 0.5)), lineWidth: isMain ? 2 : 1)
                if [0.5, 1, 2, 4, 6].contains(value), abs(log2(value / zoom)) > 0.35, let label = point(value, inset: 36) {
                    context.draw(Text(value == 0.5 ? ".5" : "\(Int(value))").font(.system(size: 13, weight: .semibold)), at: label)
                }
            }
            context.fill(Path { path in
                path.move(to: CGPoint(x: center.x - 5, y: 2))
                path.addLine(to: CGPoint(x: center.x + 5, y: 2))
                path.addLine(to: CGPoint(x: center.x, y: 26))
            }, with: .color(CameraTheme.accent))
            context.draw(Text("\(zoom, format: .number.precision(.fractionLength(1)))×")
                .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(CameraTheme.accent),
                         at: CGPoint(x: center.x, y: 42))
        }
        .frame(width: CameraTheme.canvas.width, height: 290)
        .clipped()
    }
}
