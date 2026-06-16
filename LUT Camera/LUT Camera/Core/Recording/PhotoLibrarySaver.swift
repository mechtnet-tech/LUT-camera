import AVFoundation
import Photos
import UIKit

enum PhotoLibrarySaver {
    static func saveVideo(at url: URL) async throws {
        let granted = await PermissionsService.requestPhotoLibraryAccess()
        guard granted else {
            throw PhotoLibrarySaverError.denied
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }, completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibrarySaverError.failed)
                }
            })
        }
    }

    static func saveImage(_ image: UIImage) async throws {
        let granted = await PermissionsService.requestPhotoLibraryAccess()
        guard granted else {
            throw PhotoLibrarySaverError.denied
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }, completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibrarySaverError.failed)
                }
            })
        }
    }

    static func saveImageData(_ data: Data) async throws {
        let granted = await PermissionsService.requestPhotoLibraryAccess()
        guard granted else {
            throw PhotoLibrarySaverError.denied
        }

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".heic")
        try data.write(to: tempURL)

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHPhotoLibrary.shared().performChanges({
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempURL)
                }, completionHandler: { success, error in
                    try? FileManager.default.removeItem(at: tempURL)
                    if let error {
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: PhotoLibrarySaverError.failed)
                    }
                })
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}

enum PhotoLibrarySaverError: Error {
    case denied
    case failed
}
