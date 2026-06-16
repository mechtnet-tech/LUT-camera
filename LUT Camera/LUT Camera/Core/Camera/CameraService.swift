import AVFoundation
import CoreMedia
import Foundation
import CoreVideo
import OSLog

final class CameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "minimalist.lut.camera.session.queue")
    private let videoOutputQueue = DispatchQueue(label: "minimalist.lut.camera.video.output.queue")
    private let audioOutputQueue = DispatchQueue(label: "minimalist.lut.camera.audio.output.queue")

    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let photoOutput = AVCapturePhotoOutput()

    private var videoDeviceInput: AVCaptureDeviceInput?
    private var audioDeviceInput: AVCaptureDeviceInput?
    private var currentFPS: Int = 24
    private var isConfigured = false
    private var photoCaptureCompletion: ((Data?) -> Void)?
    private var photoCaptureDelegate: PhotoCaptureDelegate?
    private var activeZoomFactor: CGFloat = 1.0

    var onVideoSampleBuffer: ((CMSampleBuffer) -> Void)?
    var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?

    override init() {
        super.init()
    }

    deinit {
    }

    func configure() async throws {
        try await PermissionsService.requestCapturePermissions()
        AppLogger.camera.info("Permissions granted, configuring session")

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraServiceError.deallocated)
                    return
                }

                guard !self.isConfigured else {
                    continuation.resume()
                    return
                }

                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1920x1080

                do {
                    try self.configureInputs()
                    self.configureOutputs()
                    self.isConfigured = true
                    self.session.commitConfiguration()
                    AppLogger.camera.info("Session configured")
                    continuation.resume()
                } catch {
                    self.session.commitConfiguration()
                    AppLogger.camera.error("Session config failed: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func start() {
        sessionQueue.async { [weak self] in
            self?.session.startRunning()
            AppLogger.camera.info("Session started")
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
            AppLogger.camera.info("Session stopped")
        }
    }

    func setPreferredFrameRate(_ fps: Int) async throws {
        currentFPS = max(1, fps)
        let fpsValue = currentFPS
        AppLogger.camera.info("Applying FPS \(fpsValue, privacy: .public)")

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.videoDeviceInput?.device else {
                    continuation.resume(throwing: CameraServiceError.missingVideoDevice)
                    return
                }

                do {
                    try device.lockForConfiguration()
                    let duration = CMTime(value: 1, timescale: CMTimeScale(fpsValue))
                    device.activeVideoMinFrameDuration = duration
                    device.activeVideoMaxFrameDuration = duration
                    device.unlockForConfiguration()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func setZoomFactor(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }

            do {
                try device.lockForConfiguration()
                let minZoom = device.minAvailableVideoZoomFactor
                let maxZoom = device.activeFormat.videoMaxZoomFactor
                let clamped = min(max(factor, minZoom), maxZoom)
                device.videoZoomFactor = clamped
                self.activeZoomFactor = clamped
                device.unlockForConfiguration()
                AppLogger.camera.debug("Zoom factor set to \(clamped, privacy: .public)")
            } catch {
                AppLogger.camera.error("Failed to set zoom factor: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func setExposureBias(_ value: Float) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }

            do {
                try device.lockForConfiguration()
                let clamped = min(max(value, device.minExposureTargetBias), device.maxExposureTargetBias)
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
                AppLogger.camera.debug("Exposure bias set to \(clamped, privacy: .public)")
            } catch {
                AppLogger.camera.error("Failed to set exposure bias: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }

            let clampedPoint = CGPoint(
                x: min(max(devicePoint.x, 0.0), 1.0),
                y: min(max(devicePoint.y, 0.0), 1.0)
            )

            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = clampedPoint
                }
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = clampedPoint
                }
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                if device.isSubjectAreaChangeMonitoringEnabled == false {
                    device.isSubjectAreaChangeMonitoringEnabled = true
                }
                device.unlockForConfiguration()
                AppLogger.camera.info("Focus set at x=\(clampedPoint.x, privacy: .public), y=\(clampedPoint.y, privacy: .public)")
            } catch {
                AppLogger.camera.error("Failed to focus: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func lockFocusAndExposure(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }

            let clampedPoint = CGPoint(
                x: min(max(devicePoint.x, 0.0), 1.0),
                y: min(max(devicePoint.y, 0.0), 1.0)
            )

            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = clampedPoint
                }
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = clampedPoint
                }
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
                // Disable monitoring so it remains locked even when device moves
                if device.isSubjectAreaChangeMonitoringEnabled {
                    device.isSubjectAreaChangeMonitoringEnabled = false
                }
                device.unlockForConfiguration()
                AppLogger.camera.info("AE/AF locked at x=\(clampedPoint.x, privacy: .public), y=\(clampedPoint.y, privacy: .public)")
            } catch {
                AppLogger.camera.error("Failed to lock AE/AF: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func getHardwareInfo() async -> CameraHardwareInfo {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.videoDeviceInput?.device else {
                    continuation.resume(returning: CameraHardwareInfo(
                        minExposureBias: -3.0,
                        maxExposureBias: 3.0,
                        maxZoomFactor: 10.0,
                        defaultZoomFactor: 1.0,
                        availableZoomFactors: [1.0]
                    ))
                    return
                }
                
                let minBias = device.minExposureTargetBias
                let maxBias = device.maxExposureTargetBias
                let maxZoom = device.activeFormat.videoMaxZoomFactor
                
                // default zoom factor
                var defaultZoom: CGFloat = 1.0
                if device.deviceType == .builtInTripleCamera || device.deviceType == .builtInDualWideCamera {
                    if let firstSwitchover = device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue {
                        defaultZoom = CGFloat(firstSwitchover)
                    }
                }
                
                // available zoom factors
                var factors: [CGFloat] = [1.0]
                let minZoom = device.minAvailableVideoZoomFactor
                if minZoom < 1.0 {
                    let roundedMin = round(minZoom * 10) / 10
                    factors.append(roundedMin)
                }
                
                let switchovers = device.virtualDeviceSwitchOverVideoZoomFactors
                for factor in switchovers {
                    let val = CGFloat(factor.doubleValue)
                    if val > 1.0 {
                        factors.append(round(val * 10) / 10)
                    }
                }
                let available = Array(Set(factors)).sorted()
                
                continuation.resume(returning: CameraHardwareInfo(
                    minExposureBias: minBias,
                    maxExposureBias: maxBias,
                    maxZoomFactor: maxZoom,
                    defaultZoomFactor: defaultZoom,
                    availableZoomFactors: available
                ))
            }
        }
    }

    func configurePreset(for mode: CaptureMode) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let preset: AVCaptureSession.Preset
            if mode == .photo {
                preset = .photo
            } else {
                if self.session.canSetSessionPreset(.hd4K3840x2160) {
                    preset = .hd4K3840x2160
                } else {
                    preset = .high
                }
            }
            guard self.session.sessionPreset != preset else { return }

            self.session.beginConfiguration()
            if self.session.canSetSessionPreset(preset) {
                self.session.sessionPreset = preset
                AppLogger.camera.info("Session preset updated to: \(preset.rawValue, privacy: .public)")
            }

            if #available(iOS 16.0, *) {
                let maxDimensions = self.videoDeviceInput?.device.activeFormat.supportedMaxPhotoDimensions ?? []
                if let largest = maxDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    self.photoOutput.maxPhotoDimensions = largest
                    AppLogger.camera.info("Photo output max dimensions set to \(largest.width)x\(largest.height, privacy: .public)")
                }
            }

            if let connection = self.videoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90
                    }
                } else {
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = .portrait
                    }
                }
            }
            self.session.commitConfiguration()

            // Restore zoom factor after preset change
            if let device = self.videoDeviceInput?.device {
                do {
                    try device.lockForConfiguration()
                    let clamped = min(max(self.activeZoomFactor, device.minAvailableVideoZoomFactor), device.activeFormat.videoMaxZoomFactor)
                    device.videoZoomFactor = clamped
                    device.unlockForConfiguration()
                } catch {
                }
            }
        }
    }

    func capturePhoto(completion: @escaping (Data?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            
            // Переводим кодек в HEVC и задаем словарь свойств сжатия
            let heicFormat: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoCompressionPropertiesKey: [
                    AVVideoQualityKey: 1.0 // 1.0 — это 100% качество, минимально возможное сжатие
                ]
            ]
            
            let settings = AVCapturePhotoSettings(format: heicFormat)
            settings.photoQualityPrioritization = .speed
            
            if #available(iOS 16.0, *) {
                settings.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
            }
            
            let delegate = PhotoCaptureDelegate(completion: completion) { [weak self] in
                self?.photoCaptureDelegate = nil
            }
            
            self.photoCaptureDelegate = delegate
            self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            AppLogger.camera.info("Photo capture requested with HEVC format and quality=1.0")
        }
    }

    private func selectBestBackCamera() -> AVCaptureDevice? {
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            return triple
        }
        if let dualWide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) {
            return dualWide
        }
        if let dual = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back) {
            return dual
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func configureInputs() throws {
        session.inputs.forEach { session.removeInput($0) }

        guard let videoDevice = selectBestBackCamera() else {
            throw CameraServiceError.missingVideoDevice
        }

        let videoInput = try AVCaptureDeviceInput(device: videoDevice)
        if session.canAddInput(videoInput) {
            session.addInput(videoInput)
            videoDeviceInput = videoInput

            // Configure default autofocus, exposure mode, and subject change notifications
            try videoDevice.lockForConfiguration()
            
            // --- ОТКЛЮЧЕНИЕ АВТОМАТИЧЕСКОГО МАКРОРЕЖИМА ---
            if #available(iOS 15.0, *) {
                if videoDevice.activePrimaryConstituentDeviceSwitchingBehavior != .unsupported {
                    videoDevice.setPrimaryConstituentDeviceSwitchingBehavior(
                        .restricted,
                        restrictedSwitchingBehaviorConditions: .videoZoomChanged
                    )
                    AppLogger.camera.info("Macro control enabled: lenses switch only via zoom")
                }
            }
            // ----------------------------------------------

            // --- ПРИНУДИТЕЛЬНОЕ ОТКЛЮЧЕНИЕ ВИДЕО HDR ---
            if videoDevice.activeFormat.isVideoHDRSupported {
                videoDevice.automaticallyAdjustsVideoHDREnabled = false
                videoDevice.isVideoHDREnabled = false
                AppLogger.camera.info("Видео HDR успешно отключено для превью")
            }
            // -------------------------------------------

            if videoDevice.isFocusModeSupported(.continuousAutoFocus) {
                videoDevice.focusMode = .continuousAutoFocus
            }
            if videoDevice.isExposureModeSupported(.continuousAutoExposure) {
                videoDevice.exposureMode = .continuousAutoExposure
            }
            if videoDevice.isSubjectAreaChangeMonitoringEnabled == false {
                videoDevice.isSubjectAreaChangeMonitoringEnabled = true
            }
            let defaultZoom = self.defaultZoomFactor
            videoDevice.videoZoomFactor = defaultZoom
            self.activeZoomFactor = defaultZoom
            videoDevice.unlockForConfiguration()
        }

        if let audioDevice = AVCaptureDevice.default(for: .audio) {
            let audioInput = try AVCaptureDeviceInput(device: audioDevice)
            if session.canAddInput(audioInput) {
                session.addInput(audioInput)
                audioDeviceInput = audioInput
            }
        }
    }

    private func configureOutputs() {
        session.outputs.forEach { session.removeOutput($0) }

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            AVVideoColorPropertiesKey as String: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            videoOutput.setSampleBufferDelegate(self, queue: videoOutputQueue)
            if let connection = videoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90
                    }
                } else {
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = .portrait
                    }
                }
            }
        }

        if session.canAddOutput(audioOutput) {
            session.addOutput(audioOutput)
            audioOutput.setSampleBufferDelegate(self, queue: audioOutputQueue)
        }

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
            if #available(iOS 16.0, *) {
                let maxDimensions = videoDeviceInput?.device.activeFormat.supportedMaxPhotoDimensions ?? []
                if let largest = maxDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                    photoOutput.maxPhotoDimensions = largest
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput {
            onVideoSampleBuffer?(sampleBuffer)
        } else if output === audioOutput {
            onAudioSampleBuffer?(sampleBuffer)
        }
    }

    private var minExposureBias: Float {
        videoDeviceInput?.device.minExposureTargetBias ?? -3.0
    }
    
    private var maxExposureBias: Float {
        videoDeviceInput?.device.maxExposureTargetBias ?? 3.0
    }
    
    private var maxZoomFactor: CGFloat {
        videoDeviceInput?.device.activeFormat.videoMaxZoomFactor ?? 10.0
    }

    private var defaultZoomFactor: CGFloat {
        guard let device = videoDeviceInput?.device else { return 1.0 }
        if device.deviceType == .builtInTripleCamera || device.deviceType == .builtInDualWideCamera {
            if let firstSwitchover = device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue {
                return CGFloat(firstSwitchover)
            }
        }
        return 1.0
    }
}

struct CameraHardwareInfo {
    let minExposureBias: Float
    let maxExposureBias: Float
    let maxZoomFactor: CGFloat
    let defaultZoomFactor: CGFloat
    let availableZoomFactors: [CGFloat]
}

enum CameraServiceError: Error {
    case deallocated
    case missingVideoDevice
}

final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let completion: @Sendable (Data?) -> Void
    let onDeinit: (@Sendable () -> Void)?

    init(completion: @escaping @Sendable (Data?) -> Void, onDeinit: (@Sendable () -> Void)? = nil) {
        self.completion = completion
        self.onDeinit = onDeinit
    }

    deinit {
        onDeinit?()
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        completion(photo.fileDataRepresentation())
    }
}
