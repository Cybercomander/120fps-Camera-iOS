/// Estados de la cámara. Patrón Estado: solo se permiten las transiciones declaradas.
nonisolated enum CaptureState: Equatable, Sendable {
    case requestingPermission, ready, starting, recording, paused, finishing, denied
    case error(String)

    func canTransition(to next: CaptureState) -> Bool {
        switch (self, next) {
        case (.requestingPermission, .ready), (.requestingPermission, .denied),
             (.denied, .ready), (.error, .ready),
             (.ready, .starting), (.ready, .denied),
             (.starting, .recording), (.starting, .finishing), (.starting, .ready),
             (.recording, .paused), (.recording, .finishing),
             (.paused, .recording), (.paused, .finishing),
             (.finishing, .ready),
             (.requestingPermission, .error), (.ready, .error), (.starting, .error), (.finishing, .error):
            true
        default:
            false
        }
    }
}
