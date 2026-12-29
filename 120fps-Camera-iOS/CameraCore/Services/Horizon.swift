import CoreMotion
import Observation

/// Sigue la posición del iPhone con el acelerómetro, aun con el bloqueo de rotación. Patrones Singleton y Observador.
/// Sustituye a `RotationCoordinator`, que informa horizontal cuando el iPhone está inclinado hacia arriba.
@Observable
final class Horizon {
    static let shared = Horizon()
    /// Última posición clara; empieza en vertical, como la pantalla.
    private(set) var turn = DeviceTurn.portrait
    @ObservationIgnored private let motion = CMMotionManager()

    private init() {}

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.2
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.acceleration, let next = DeviceTurn(gravityX: gravity.x, y: gravity.y) else { return }
            MainActor.assumeIsolated { if let self, self.turn != next { self.turn = next } }
        }
    }
}
