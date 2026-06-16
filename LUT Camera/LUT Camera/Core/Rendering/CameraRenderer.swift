import AVFoundation
import CoreGraphics
import CoreImage
import Metal
import MetalKit
import UIKit
import OSLog

final class CameraRenderer: NSObject, MTKViewDelegate {
    private let processingQueue = DispatchQueue(label: "minimalist.lut.camera.renderer.queue")
    private let lock = NSLock()
    private let ciContext: CIContext
    private let commandQueue: MTLCommandQueue?
    private let device: MTLDevice?
    private var textureCache: CVMetalTextureCache?
    private let lutPipeline: LUTPipeline?

    private var latestPixelBuffer: CVPixelBuffer?
    private var exposure: Float = 0

    override init() {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: NSNull()
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            self.device = device
            self.commandQueue = device.makeCommandQueue()
            self.ciContext = CIContext(mtlDevice: device, options: options)
            self.lutPipeline = try? LUTPipeline(device: device)
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        } else {
            self.device = nil
            self.commandQueue = nil
            self.ciContext = CIContext(options: options)
            self.lutPipeline = nil
        }
        super.init()
    }

    func setExposure(_ value: Float) {
        lock.lock()
        self.exposure = value
        lock.unlock()
    }

    func loadLUT(named filename: String) {
        processingQueue.async {
            try? self.lutPipeline?.load(named: filename)
            AppLogger.lut.info("Renderer LUT loaded: \(filename, privacy: .public)")
        }
    }

    func enqueue(sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        
        lock.lock()
        self.latestPixelBuffer = pixelBuffer
        lock.unlock()
    }

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandQueue = commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let device = device,
              let textureCache = textureCache else { return }

        lock.lock()
        let pixelBuffer = latestPixelBuffer
        let currentExposure = exposure
        lock.unlock()
        
        guard let sourcePixelBuffer = pixelBuffer else { return }
        let width = CVPixelBufferGetWidth(sourcePixelBuffer)
        let height = CVPixelBufferGetHeight(sourcePixelBuffer)

        var cvTextureOut: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,
                                                  textureCache,
                                                  sourcePixelBuffer,
                                                  nil,
                                                  .bgra8Unorm,
                                                  width,
                                                  height,
                                                  0,
                                                  &cvTextureOut)
        
        guard let cvTexture = cvTextureOut,
              let inTexture = CVMetalTextureGetTexture(cvTexture) else { return }

        // Create output texture for compute shader
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderWrite, .shaderRead]
        guard let outTexture = device.makeTexture(descriptor: desc) else { return }

        // Apply LUT via Metal Compute Shader
        if lutPipeline?.lutTexture != nil {
            lutPipeline?.encode(commandBuffer: commandBuffer, inTexture: inTexture, outTexture: outTexture, exposure: currentExposure)
        } else {
            // If no LUT, just use the input texture (copy or fallback)
            let blit = commandBuffer.makeBlitCommandEncoder()
            blit?.copy(from: inTexture, to: outTexture)
            blit?.endEncoding()
        }

        // Convert back to CIImage for aspect fill and orientation
        var finalImage = CIImage(mtlTexture: outTexture, options: [.colorSpace: CGColorSpaceCreateDeviceRGB()]) ?? CIImage(cvPixelBuffer: sourcePixelBuffer)
        finalImage = portraitImage(from: finalImage)

        let drawableSize = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        let fittedImage = aspectFill(finalImage, into: drawableSize)

        ciContext.render(
            fittedImage,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: CGRect(origin: .zero, size: drawableSize),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
    }

    private func portraitImage(from image: CIImage) -> CIImage {
        // Metal textures are upside down in CoreImage
        let flipped = image.oriented(.downMirrored)
        return flipped.extent.width > flipped.extent.height ? flipped.oriented(.right) : flipped
    }

    private func aspectFill(_ image: CIImage, into size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, size.width > 0, size.height > 0 else {
            return image
        }

        let normalized = image.transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        )
        let scale = max(size.width / extent.width, size.height / extent.height)
        let scaledSize = CGSize(width: extent.width * scale, height: extent.height * scale)
        let translated = normalized
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(
                by: CGAffineTransform(
                    translationX: (size.width - scaledSize.width) / 2.0,
                    y: (size.height - scaledSize.height) / 2.0
                )
            )

        return translated.cropped(to: CGRect(origin: .zero, size: size))
    }
}
