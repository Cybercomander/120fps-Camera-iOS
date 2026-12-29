/// Traduce el zoom mostrado (.5× a 6×) a lente y factor. A 120 fps no hay cámara virtual,
/// por lo que cada lente se usa por separado y no se cambia mientras se graba.
nonisolated struct ZoomPlan: Equatable, Sendable {
    var ultraWide: Bool
    var factor: Double
    var display: Double
}

nonisolated extension ZoomPlan {
    static func display(factor: Double, ultraWide: Bool) -> Double { ultraWide ? factor * 0.5 : factor }

    init(display requested: Double, isRecording: Bool, ultraWide current: Bool, isFront: Bool) {
        let minimum: Double = isFront || (isRecording && !current) ? 1 : 0.5
        let display = min(max(requested, minimum), 6)
        let ultraWide = !isFront && (isRecording ? current : display < 1)
        self.init(ultraWide: ultraWide, factor: ultraWide ? display / 0.5 : display, display: display)
    }
}
