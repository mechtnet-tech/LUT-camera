import SwiftUI
import Combine
import AVFoundation
import CoreImage
import UIKit
import OSLog
import Photos
import ImageIO

@MainActor
final class CameraViewModel: NSObject, ObservableObject {
    @Published private(set) var cameraSession = AVCaptureSession()
    @Published var captureMode: CaptureMode = .video
    @Published var selectedFPS: Int = 30
    @Published var selectedLUTIndex: Int = 0
    @Published var exposureValue: Float = 0
    @Published var isConfigured = false
    @Published var isRecording = false
    @Published var focusPoint: CGPoint?
    @Published var currentZoomFactor: CGFloat = 1.0
    @Published var exposureGestureValue: Float = 0
    @Published var recordingDuration: TimeInterval = 0
    @Published var availableZoomFactors: [CGFloat] = [1.0]
    @Published var galleryThumbnail: UIImage? = nil
    @Published var minExposureBias: Float = -3.0
    @Published var maxExposureBias: Float = 3.0
    @Published var maxZoomFactor: CGFloat = 10.0
    @Published var isLockedAEAF = false

    var recordingDurationText: String {
        let minutes = Int(recordingDuration) / 60
        let seconds = Int(recordingDuration) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    var currentLUTDisplayName: String {
        guard lutItems.indices.contains(selectedLUTIndex) else {
            return lutItems.first?.displayName ?? ""
        }
        return lutItems[selectedLUTIndex].displayName
    }

    let resolutionText = "FHD"
    let availableFPS = [30]
    let lutItems = LUTCatalog.defaultItems

    private let cameraService = CameraService()
    private let recordingService = RecordingService()
    let previewRenderer = CameraRenderer()
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    private var lutPipeline: LUTPipeline?
    private var cancellables = Set<AnyCancellable>()
    private var isObserverRegistered = false
    private var recordingTimer: Timer?

    override init() {
        if let device = MTLCreateSystemDefaultDevice() {
            self.lutPipeline = try? LUTPipeline(device: device)
        }
        super.init()
        cameraSession = cameraService.session
        let renderer = self.previewRenderer
        let recorder = self.recordingService
        cameraService.onVideoSampleBuffer = { sampleBuffer in
            renderer.enqueue(sampleBuffer: sampleBuffer)
            if recorder.isRecording {
                recorder.append(videoSampleBuffer: sampleBuffer)
            }
        }
        cameraService.onAudioSampleBuffer = { sampleBuffer in
            recorder.append(audioSampleBuffer: sampleBuffer)
        }

        // Observe subject area changes to automatically reset focus
        NotificationCenter.default.publisher(for: AVCaptureDevice.subjectAreaDidChangeNotification)
            .sink { [weak self] _ in
                guard let self = self else { return }
                Task { @MainActor in
                    self.focusPoint = nil
                    self.isLockedAEAF = false
                }
            }
            .store(in: &cancellables)
    }

    func prepareCamera() async {
        guard !isConfigured else { return }

        do {
            try await cameraService.configure()
            cameraService.configurePreset(for: captureMode)
            try await cameraService.setPreferredFrameRate(30)
            cameraService.start()
            try? loadSelectedLUT()
            previewRenderer.loadLUT(named: currentLUTFilename)
            previewRenderer.setExposure(0) // rely on hardware exposure
            recordingService.loadLUT(named: currentLUTFilename)
            recordingService.setExposure(0) // rely on hardware exposure
            // Set zoom factors, biases, and load gallery thumbnail asynchronously on the safe GCD thread
            let info = await cameraService.getHardwareInfo()
            self.availableZoomFactors = info.availableZoomFactors
            self.minExposureBias = info.minExposureBias
            self.maxExposureBias = info.maxExposureBias
            self.maxZoomFactor = info.maxZoomFactor
            self.loadGalleryThumbnail()
            self.currentZoomFactor = info.defaultZoomFactor
            cameraService.setZoomFactor(info.defaultZoomFactor)
            
            isConfigured = true
            AppLogger.camera.info("Camera configured, fps=30, lut=\(self.currentLUTFilename, privacy: .public)")
        } catch {
            isConfigured = false
            AppLogger.camera.error("Camera config failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func shutdownCamera() {
        cameraService.stop()
        if isObserverRegistered {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
            isObserverRegistered = false
        }
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    func shutterTapped() {
        if captureMode == .photo {
            capturePhoto()
        } else {
            isRecording ? stopRecording() : startRecording()
        }
    }

    func libraryTapped() {
        // Open preview or gallery flow.
    }

    func setCaptureMode(_ mode: CaptureMode) {
        captureMode = mode
        AppLogger.ui.info("Capture mode changed to \(mode.rawValue, privacy: .public)")
        cameraService.configurePreset(for: mode)
        Task {
            try? await cameraService.setPreferredFrameRate(30)
        }
    }

    func nextLUT() {
        guard !lutItems.isEmpty else { return }
        selectedLUTIndex = (selectedLUTIndex + 1) % lutItems.count
        applyCurrentLUT()
        AppLogger.lut.info("Next LUT: \(self.currentLUTFilename, privacy: .public)")
    }

    func previousLUT() {
        guard !lutItems.isEmpty else { return }
        selectedLUTIndex = (selectedLUTIndex - 1 + lutItems.count) % lutItems.count
        applyCurrentLUT()
        AppLogger.lut.info("Previous LUT: \(self.currentLUTFilename, privacy: .public)")
    }

    func setFPS(_ fps: Int) {
        selectedFPS = fps
        AppLogger.camera.info("FPS set to \(fps, privacy: .public)")
        Task {
            try? await cameraService.setPreferredFrameRate(fps)
        }
    }

    func setExposure(_ value: Float) {
        let delta = abs(value - exposureValue)
        guard delta > 0.02 || value == minExposureBias || value == maxExposureBias || value == 0 else { return }

        exposureValue = value
        AppLogger.camera.debug("Exposure set to \(value, privacy: .public)")
        cameraService.setExposureBias(value)
        previewRenderer.setExposure(0) // Rely on hardware
        recordingService.setExposure(0) // Rely on hardware
    }

    func setZoom(_ factor: CGFloat) {
        currentZoomFactor = factor
        AppLogger.camera.debug("Zoom set to \(factor, privacy: .public)")
        cameraService.setZoomFactor(factor)
    }

    func focus(at point: CGPoint) {
        isLockedAEAF = false
        cameraService.focus(at: point)
        focusPoint = point
        // DO NOT reset exposure
        AppLogger.camera.info("Focus at x=\(point.x, privacy: .public), y=\(point.y, privacy: .public)")
    }

    func lockAEAF(at screenPoint: CGPoint, in previewSize: CGSize) {
        let devicePoint = cameraPoint(from: screenPoint, in: previewSize)
        cameraService.lockFocusAndExposure(at: devicePoint)
        focusPoint = screenPoint
        isLockedAEAF = true
        // DO NOT reset exposure
        AppLogger.camera.info("AE/AF Locked at screen x=\(screenPoint.x, privacy: .public), y=\(screenPoint.y, privacy: .public)")
    }

    func startRecording() {
        guard !isRecording else { return }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lut-camera-\(UUID().uuidString)")
            .appendingPathExtension("mov")

        do {
            try recordingService.prepareRecording(to: url)
            isRecording = true
            recordingDuration = 0
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                Task { @MainActor in
                    self.recordingDuration += 1
                }
            }
            AppLogger.storage.info("Recording started: \(url.lastPathComponent, privacy: .public)")
        } catch {
            isRecording = false
            AppLogger.storage.error("Failed to start recording: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stopRecording() {
        guard isRecording else { return }

        recordingTimer?.invalidate()
        recordingTimer = nil

        recordingService.finish { url in
            guard let url else { return }

            Task {
                _ = try? await PhotoLibrarySaver.saveVideo(at: url)
                AppLogger.storage.info("Video saved to Photos")
            }
        }

        isRecording = false
    }

    func cameraPoint(from viewPoint: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let normalizedX = viewPoint.x / size.width
        let normalizedY = viewPoint.y / size.height
        let cameraX = min(max(normalizedY, 0.0), 1.0)
        let cameraY = min(max(1.0 - normalizedX, 0.0), 1.0)
        return CGPoint(x: cameraX, y: cameraY)
    }

    func applyExposureDrag(_ deltaY: CGFloat) {
        let nextValue = exposureGestureValue + Float(-deltaY / 80.0)
        let clamped = min(max(nextValue, -3.0), 3.0)
        exposureGestureValue = clamped
        setExposure(clamped)
    }

    func capturePhoto() {
        cameraService.capturePhoto { [weak self] data in
            guard let self, let data else { return }
            Task { @MainActor in
                do {
                    let processedData = try self.processCapturedPhotoData(data)
                    try await PhotoLibrarySaver.saveImageData(processedData)
                    AppLogger.storage.info("Photo saved to Photos")
                } catch {
                    AppLogger.storage.error("Photo save failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func processCapturedPhotoData(_ data: Data) throws -> Data {
        guard let inputImage = CIImage(data: data) else {
            throw PhotoProcessingError.unreadableData
        }

        let outputImage = lutPipeline?.outputImage(from: inputImage, exposure: 0, ciContext: ciContext) ?? inputImage
        guard let cgImage = ciContext.createCGImage(outputImage, from: outputImage.extent) else {
            throw PhotoProcessingError.renderFailed
        }

        // Extract original metadata
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw PhotoProcessingError.metadataExtractionFailed
        }

        let processedData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(processedData, AVFileType.heic as CFString, 1, nil) else {
            throw PhotoProcessingError.renderFailed
        }

        var properties = metadata
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0 // 100% quality

        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoProcessingError.renderFailed
        }

        return processedData as Data
    }

    private var currentLUTFilename: String {
        guard lutItems.indices.contains(selectedLUTIndex) else {
            return lutItems.first?.filename ?? ""
        }
        return lutItems[selectedLUTIndex].filename
    }

    private func applyCurrentLUT() {
        guard !currentLUTFilename.isEmpty else { return }
        try? loadSelectedLUT()
        previewRenderer.loadLUT(named: currentLUTFilename)
        recordingService.loadLUT(named: currentLUTFilename)
    }

    private func loadSelectedLUT() throws {
        guard lutItems.indices.contains(selectedLUTIndex) else { return }
        try lutPipeline?.load(named: lutItems[selectedLUTIndex].filename)
    }
    func loadGalleryThumbnail() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            Task {
                let granted = await PermissionsService.requestPhotoLibraryAccess()
                if granted {
                    self.registerPhotoObserver()
                    self.loadGalleryThumbnail()
                }
            }
            return
        }

        registerPhotoObserver()

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1
        
        let assets = PHAsset.fetchAssets(with: fetchOptions)
        guard let lastAsset = assets.firstObject else {
            self.galleryThumbnail = nil
            return
        }
        
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        
        manager.requestImage(for: lastAsset,
                             targetSize: CGSize(width: 120, height: 120),
                             contentMode: .aspectFill,
                             options: options) { [weak self] image, _ in
            guard let self = self else { return }
            Task { @MainActor in
                self.galleryThumbnail = image
            }
        }
    }

    private func registerPhotoObserver() {
        guard !isObserverRegistered else { return }
        PHPhotoLibrary.shared().register(self)
        isObserverRegistered = true
    }
}

extension CameraViewModel: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            self.loadGalleryThumbnail()
        }
    }
}

enum PhotoProcessingError: Error {
    case unreadableData
    case renderFailed
    case metadataExtractionFailed
}
