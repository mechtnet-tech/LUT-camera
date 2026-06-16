import Foundation
import AVFoundation
import Photos

enum PermissionsService {
    static func requestCapturePermissions() async throws {
        let cameraGranted = await requestCameraAccess()
        let microphoneGranted = await requestMicrophoneAccess()

        guard cameraGranted, microphoneGranted else {
            throw PermissionsError.denied
        }
    }

    static func requestPhotoLibraryAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status == .authorized || status == .limited)
            }
        }
    }

    private static func requestCameraAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .video) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private static func requestMicrophoneAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

enum PermissionsError: Error {
    case denied
}
