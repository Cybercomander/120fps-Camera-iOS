import Foundation
import Photos

/// Carpeta de clips. Un archivo solo sale de `pendingFolder` cuando Fotos confirma que lo guardó.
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

    private static func requirePhotosPermission() async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func newClipURL() -> URL {
        try? FileManager.default.createDirectory(at: pendingFolder, withIntermediateDirectories: true)
        return pendingFolder.appending(path: "\(UUID().uuidString).mov")
    }

    /// Clips sin guardar, incluidos los que dejó un cierre inesperado de la app.
    func pending() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: pendingFolder, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "mov" } ?? []
    }

    /// Guarda en Fotos y conserva una sola copia local para la revisión.
    func save(_ url: URL) async throws -> URL {
        try await saver(url)
        try? FileManager.default.removeItem(at: lastClip)
        try FileManager.default.moveItem(at: url, to: lastClip)
        return lastClip
    }
}
