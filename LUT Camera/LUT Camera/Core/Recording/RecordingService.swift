import Foundation
import AVFoundation
import CoreMedia
import CoreImage
import CoreGraphics
import CoreVideo
import OSLog
import Metal

final class RecordingService {
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var videoAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var recordingURL: URL?
    private var isSessionStarted = false
    private(set) var isRecording = false
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    
    private let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private var commandQueue: MTLCommandQueue?
    private var textureCache: CVMetalTextureCache?
    private var lutPipeline: LUTPipeline?
    
    private var exposure: Float = 0

    init() {
        if let device = device {
            self.commandQueue = device.makeCommandQueue()
            self.lutPipeline = try? LUTPipeline(device: device)
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        }
    }

    func prepareRecording(to url: URL, width: Int = 1080, height: Int = 1920) throws {
        guard writer == nil else { return }

        recordingURL = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: 12_000_000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compressionProperties
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 64_000
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = true

        if let writer {
            if writer.canAdd(videoInput) { writer.add(videoInput) }
            if writer.canAdd(audioInput) { writer.add(audioInput) }
        }

        self.videoInput = videoInput
        self.audioInput = audioInput
        self.videoAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        isRecording = true
    }

    func loadLUT(named filename: String) {
        try? lutPipeline?.load(named: filename)
        AppLogger.lut.info("Recording LUT loaded: \(filename, privacy: .public)")
    }

    func setExposure(_ value: Float) {
        exposure = value
    }

    func start(at time: CMTime) {
        guard let writer, !isSessionStarted else { return }
        writer.startWriting()
        writer.startSession(atSourceTime: time)
        isSessionStarted = true
    }

    func append(videoSampleBuffer: CMSampleBuffer) {
        guard let adaptor = videoAdaptor,
              let input = videoInput,
              let sourcePixelBuffer = CMSampleBufferGetImageBuffer(videoSampleBuffer) else { return }

        let timestamp = CMSampleBufferGetPresentationTimeStamp(videoSampleBuffer)
        if !isSessionStarted {
            start(at: timestamp)
        }

        guard input.isReadyForMoreMediaData else { return }

        guard let pixelBufferPool = adaptor.pixelBufferPool else { return }
        var renderPixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &renderPixelBuffer)
        guard status == kCVReturnSuccess, let renderPixelBuffer = renderPixelBuffer else { return }

        // Setup Metal processing
        let srcWidth = CVPixelBufferGetWidth(sourcePixelBuffer)
        let srcHeight = CVPixelBufferGetHeight(sourcePixelBuffer)
        
        var finalImage: CIImage
        
        if let device = device, let commandQueue = commandQueue, let textureCache = textureCache, let commandBuffer = commandQueue.makeCommandBuffer() {
            var cvTextureOut: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,
                                                      textureCache,
                                                      sourcePixelBuffer,
                                                      nil,
                                                      .bgra8Unorm,
                                                      srcWidth,
                                                      srcHeight,
                                                      0,
                                                      &cvTextureOut)
            
            if let cvTexture = cvTextureOut, let inTexture = CVMetalTextureGetTexture(cvTexture) {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: srcWidth, height: srcHeight, mipmapped: false)
                desc.usage = [.shaderWrite, .shaderRead]
                
                if let outTexture = device.makeTexture(descriptor: desc) {
                    if lutPipeline?.lutTexture != nil {
                        lutPipeline?.encode(commandBuffer: commandBuffer, inTexture: inTexture, outTexture: outTexture, exposure: exposure)
                    } else {
                        let blit = commandBuffer.makeBlitCommandEncoder()
                        blit?.copy(from: inTexture, to: outTexture)
                        blit?.endEncoding()
                    }
                    commandBuffer.commit()
                    commandBuffer.waitUntilCompleted()
                    
                    finalImage = CIImage(mtlTexture: outTexture, options: [.colorSpace: CGColorSpaceCreateDeviceRGB()]) ?? CIImage(cvPixelBuffer: sourcePixelBuffer)
                } else {
                    finalImage = CIImage(cvPixelBuffer: sourcePixelBuffer)
                }
            } else {
                finalImage = CIImage(cvPixelBuffer: sourcePixelBuffer)
            }
        } else {
            finalImage = CIImage(cvPixelBuffer: sourcePixelBuffer)
        }

        // Apply orientation fix
        let flippedInput = finalImage.oriented(.downMirrored)
        let rotatedInput = flippedInput.extent.width > flippedInput.extent.height ? flippedInput.oriented(.right) : flippedInput

        ciContext.render(
            rotatedInput,
            to: renderPixelBuffer,
            bounds: rotatedInput.extent,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        adaptor.append(renderPixelBuffer, withPresentationTime: timestamp)
    }

    func append(audioSampleBuffer: CMSampleBuffer) {
        guard let input = audioInput, input.isReadyForMoreMediaData else { return }
        if !isSessionStarted {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(audioSampleBuffer)
            start(at: timestamp)
        }
        input.append(audioSampleBuffer)
    }

    func finish(completion: @escaping (URL?) -> Void) {
        guard let writer else {
            completion(nil)
            return
        }

        if writer.status == .writing {
            videoInput?.markAsFinished()
            audioInput?.markAsFinished()
            writer.finishWriting { [weak self, recordingURL] in
                self?.reset()
                completion(recordingURL)
            }
        } else {
            writer.cancelWriting()
            reset()
            completion(nil)
        }
    }

    func cancel() {
        writer?.cancelWriting()
        reset()
    }

    private func reset() {
        writer = nil
        videoInput = nil
        audioInput = nil
        videoAdaptor = nil
        recordingURL = nil
        isSessionStarted = false
        isRecording = false
    }
}
