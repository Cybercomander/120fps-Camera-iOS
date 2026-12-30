import AVFoundation

/// Sujeto detectado en CINE. `area` usa coordenadas de la salida de metadatos (0 a 1).
nonisolated struct Subject: Identifiable, Equatable, Sendable {
    let id: Int
    let area: CGRect
    let isFocused: Bool

    /// Sujeto bajo el dedo. Si varios recuadros se enciman, gana el más pequeño.
    static func touched(at point: CGPoint, in boxes: [(subject: Subject, area: CGRect)]) -> Subject? {
        boxes.filter { $0.area.contains(point) }.min { $0.area.width * $0.area.height < $1.area.width * $1.area.height }?.subject
    }
}

/// Adaptador de los metadatos de la cámara: sujetos en CINE y códigos QR en FOTO. Solo avisa cuando algo cambia.
nonisolated final class MetadataDelegate: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    private let sink: AsyncStream<CaptureEvent>.Continuation
    private var subjects: [Subject] = []

    init(sink: AsyncStream<CaptureEvent>.Continuation) { self.sink = sink }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let code = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first { return _ = sink.yield(.code(code)) }
        let next = Self.subjects(in: objects.map { (id: $0.objectID, group: $0.groupID, type: $0.type, area: $0.bounds, isFocused: $0.cinematicVideoFocusMode != .none) })
        guard next != subjects else { return }
        subjects = next
        sink.yield(.subjects(next))
    }

    /// La cara y el cuerpo de una persona llegan por separado: se muestra uno solo, con preferencia por la cara.
    static func subjects(in objects: [(id: Int, group: Int, type: AVMetadataObject.ObjectType, area: CGRect, isFocused: Bool)]) -> [Subject] {
        func rank(_ type: AVMetadataObject.ObjectType) -> Int { type == .face ? 0 : type == .humanBody || type == .humanFullBody ? 2 : 1 }
        let groups = Dictionary(grouping: objects.filter { $0.id >= 0 }) { $0.group >= 0 ? "g\($0.group)" : "o\($0.id)" }
        return groups.values.compactMap { group in
            group.min { rank($0.type) < rank($1.type) }.map { Subject(id: $0.id, area: $0.area, isFocused: group.contains(where: \.isFocused)) }
        }
        .sorted { $0.id < $1.id }
    }
}

nonisolated enum LinkFilter {
    /// Solo páginas web: un código podría llamar por teléfono o ejecutar algo.
    static func url(from text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else { return nil }
        return url
    }
}
