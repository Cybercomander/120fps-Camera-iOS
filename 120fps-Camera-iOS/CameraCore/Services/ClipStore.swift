import Foundation
import Photos

/// Carpeta de videos y fotos. Un archivo solo sale de `pendingFolder` cuando Fotos confirma que lo guardó.
nonisolated struct ClipStore: Sendable {
    let pendingFolder: URL
    let lastClip: URL
    let saver: @Sendable (URL) async throws -> Void
    var photoSaver: @Sendable (Data) async throws -> Void = { data in
        try await requirePhotosPermission()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }

    static let photos = ClipStore(
        pendingFolder: .applicationSupportDirectory.appending(path: "Recordings"),
        lastClip: .cachesDirectory.appending(path: "last.mov"),
        saver: { url in
            try await requirePhotosPermission()
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        })

    /// Clips de la extensión: la carpeta de la sesión pasa a la app cuando iOS cierra la extensión.
    static func locked(_ folder: URL) -> ClipStore {
        ClipStore(pendingFolder: folder, lastClip: .cachesDirectory.appending(path: "last.mov"), saver: photos.saver)
    }

    private static func requirePhotosPermission() async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func newClipURL() -> URL { newURL(extension: "mov") }

    private func newURL(extension type: String) -> URL {
        try? FileManager.default.createDirectory(at: pendingFolder, withIntermediateDirectories: true)
        return pendingFolder.appending(path: "\(UUID().uuidString).\(type)")
    }

    private static let photoType = "heic"
    static func isPhoto(_ url: URL) -> Bool { url.pathExtension == photoType }
    private static func isCapture(_ url: URL) -> Bool { url.pathExtension == "mov" || isPhoto(url) }

    /// Videos y fotos sin guardar, incluidos los que dejó un cierre inesperado de la app.
    func pending() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: pendingFolder, includingPropertiesForKeys: nil))?
            .filter(Self.isCapture) ?? []
    }

    /// Pasa a pendientes los clips que la extensión de pantalla bloqueada no alcanzó a guardar.
    /// Una carpeta solo se libera si todos sus clips se movieron. Devuelve cuántos llegaron.
    func adopt(_ folders: [URL], release: (URL) async throws -> Void) async -> Int {
        var adopted = 0
        for folder in folders {
            // Si no se puede leer, no se sabe si hay clips: se conserva para el siguiente intento.
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            let clips = files.filter(Self.isCapture)
            let moved = clips.filter { (try? FileManager.default.moveItem(at: $0, to: newURL(extension: $0.pathExtension))) != nil }.count
            adopted += moved
            if moved == clips.count { try? await release(folder) }
        }
        return adopted
    }

    /// Guarda en Fotos y conserva una sola copia local para la revisión.
    /// Después de que Fotos confirma ya no falla: reportar un error haría que el clip se guardara dos veces.
    func save(_ url: URL) async throws -> URL? {
        try await saver(url)
        try? FileManager.default.removeItem(at: lastClip)
        do {
            try FileManager.default.moveItem(at: url, to: lastClip)
            return lastClip
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    /// La foto se escribe antes de enviarla: si Fotos falla o la app se cierra, queda pendiente.
    func savePhoto(_ data: Data) async throws {
        let url = newURL(extension: Self.photoType)
        try data.write(to: url)
        try await savePhoto(at: url)
    }

    func savePhoto(at url: URL) async throws {
        try await photoSaver(Data(contentsOf: url))
        try? FileManager.default.removeItem(at: url)
    }
}
