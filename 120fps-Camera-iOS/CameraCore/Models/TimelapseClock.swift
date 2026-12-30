import CoreMedia

/// Decide qué fotogramas conserva un time-lapse. Algoritmo: muestreo a intervalo fijo de `speed / 30` segundos,
/// con posiciones consecutivas a 30 fps para que el video no tenga huecos aunque la cámara se retrase.
nonisolated struct TimelapseClock: Sendable {
    let speed: Int
    private var start: CMTime?
    private var last: CMTime?
    private var pausedAt: CMTime?
    private var paused = CMTime.zero
    private var count = 0

    init(speed: Int) { self.speed = speed }

    /// Tiempo real grabado, sin las pausas.
    var seconds: Double {
        guard let start, let last else { return 0 }
        return (last - start - paused).seconds
    }

    /// Lugar del fotograma en el video; `nil` si no se conserva.
    mutating func position(of time: CMTime) -> CMTime? {
        guard pausedAt == nil, last.map({ time > $0 }) ?? true else { return nil }
        if start == nil { start = time }
        last = time
        guard time - start! - paused >= CMTime(value: CMTimeValue(count * speed), timescale: 30) else { return nil }
        defer { count += 1 }
        return CMTime(value: CMTimeValue(count), timescale: 30)
    }

    /// La pausa se cuenta desde el último fotograma recibido.
    mutating func pause(at time: CMTime) { if pausedAt == nil { pausedAt = last ?? time } }

    mutating func resume(at time: CMTime) {
        guard let pausedAt else { return }
        if start != nil { paused = paused + (time - pausedAt) }
        last = time
        self.pausedAt = nil
    }
}
