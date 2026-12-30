import Foundation
import Photos
import UniformTypeIdentifiers

/// Carpeta de videos y fotos. Un archivo solo sale de `pendingFolder` cuando Fotos confirma que lo guardó.
nonisolated struct ClipStore: Sendable {
    let pendingFolder: URL
    let lastClip: URL
    let saver: @Sendable (URL) async throws -> Void
    var photoSaver: @Sendable (PhotoCapture) async throws -> Void = { photo in
        try await requirePhotosPermission()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: photo.isProxy ? .photoProxy : .photo, data: photo.data, options: nil)
            guard let movie = photo.livePhoto else { return }
            // La extensión propia no dice que es un video: se declara el tipo.
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = UTType.quickTimeMovie.identifier
            request.addResource(with: .pairedVideo, fileURL: movie, options: options)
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

    private static let photoType = "heic", proxyType = "proxy", liveType = "live"
    static func isPhoto(_ url: URL) -> Bool { url.pathExtension == photoType || url.pathExtension == proxyType }
    /// El video Live comparte el nombre de su foto. Su extensión evita confundirlo con un clip.
    private static func companion(of url: URL) -> URL { url.deletingPathExtension().appendingPathExtension(liveType) }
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
            let moved = clips.filter(adopt).count
            adopted += moved
            if moved == clips.count { try? await release(folder) }
        }
        return adopted
    }

    /// Mueve primero el video Live: si la foto falla, el par regresa completo a su carpeta.
    private func adopt(_ clip: URL) -> Bool {
        let files = FileManager.default
        let target = newURL(extension: clip.pathExtension)
        let (movie, movieTarget) = (Self.companion(of: clip), Self.companion(of: target))
        do {
            if files.fileExists(atPath: movie.path) { try files.moveItem(at: movie, to: movieTarget) }
            try files.moveItem(at: clip, to: target)
            return true
        } catch {
            try? files.moveItem(at: movieTarget, to: movie)
            return false
        }
    }

    /// Borra una captura con su video Live. La foto va primero, para que un cierre a la mitad no la guarde dos veces.
    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        if Self.isPhoto(url) { try? FileManager.default.removeItem(at: Self.companion(of: url)) }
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
    func savePhoto(_ photo: PhotoCapture) async throws { try await savePhoto(at: store(photo)) }

    /// Deja la foto en pendientes, sin enviarla a Fotos.
    func store(_ photo: PhotoCapture) throws -> URL {
        let url = newURL(extension: photo.isProxy ? Self.proxyType : Self.photoType)
        // Sin su video, la foto se guarda igual.
        if let movie = photo.livePhoto { try? FileManager.default.moveItem(at: movie, to: Self.companion(of: url)) }
        try photo.data.write(to: url)
        return url
    }

    func savePhoto(at url: URL) async throws {
        let movie = Self.companion(of: url)
        try await photoSaver(PhotoCapture(data: Data(contentsOf: url), isProxy: url.pathExtension == Self.proxyType,
                                          livePhoto: FileManager.default.fileExists(atPath: movie.path) ? movie : nil))
        remove(url)
    }
}
