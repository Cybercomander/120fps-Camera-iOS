import CoreMotion
import Observation

/// Sigue la posición del iPhone con el acelerómetro, aun con el bloqueo de rotación. Patrones Singleton y Observador.
/// Sustituye a `RotationCoordinator`, que informa horizontal cuando el iPhone está inclinado hacia arriba.
@Observable
final class Horizon {
    static let shared = Horizon()
    /// Última posición clara; empieza en vertical, como la pantalla.
    private(set) var turn = DeviceTurn.portrait
    /// Grados que faltan para quedar a nivel; solo se mide con el nivel encendido.
    private(set) var tilt: Double?
    var measuresTilt = false {
        didSet {
            motion.accelerometerUpdateInterval = measuresTilt ? 1.0 / 30 : 0.2
            if !measuresTilt { tilt = nil }
        }
    }
    @ObservationIgnored private let motion = CMMotionManager()

    private init() { motion.accelerometerUpdateInterval = 0.2 }

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.acceleration else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if let next = DeviceTurn(gravityX: gravity.x, y: gravity.y), self.turn != next { self.turn = next }
                if self.measuresTilt { self.tilt = Self.tilt(gravityX: gravity.x, y: gravity.y) }
            }
        }
    }

    /// Giro en pantalla, en sentido horario, que deja una línea paralela al horizonte: el contrario al del iPhone.
    static func lineDegrees(tilt: Double, _ turn: DeviceTurn) -> Double { -tilt - turn.degrees }

    /// Desviación respecto al lado más cercano, entre -45 y 45 grados. Sin valor si el iPhone está casi plano.
    static func tilt(gravityX x: Double, y: Double) -> Double? {
        guard (x * x + y * y).squareRoot() > 0.25 else { return nil }
        let angle = atan2(x, -y) * 180 / .pi
        return angle - (angle / 90).rounded() * 90
    }
}
