import Metal
import CoreVideo
import Foundation
import CoreImage

final class LUTPipeline {
    private let device: MTLDevice
    private let computePipelineState: MTLComputePipelineState
    private(set) var lutTexture: MTLTexture?

    init(device: MTLDevice) throws {
        self.device = device
        guard let library = device.makeDefaultLibrary(),
              let function = library.makeFunction(name: "applyLUT") else {
            throw NSError(domain: "LUTPipeline", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to find applyLUT in Metal library."])
        }
        self.computePipelineState = try device.makeComputePipelineState(function: function)
    }

    func load(named name: String) throws {
        self.lutTexture = try LUTParser.create3DLUT(named: name, device: device)
    }

    func encode(commandBuffer: MTLCommandBuffer, inTexture: MTLTexture, outTexture: MTLTexture, exposure: Float) {
        guard let lutTexture = self.lutTexture else { return }
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }

        encoder.setComputePipelineState(computePipelineState)
        encoder.setTexture(inTexture, index: 0)
        encoder.setTexture(outTexture, index: 1)
        encoder.setTexture(lutTexture, index: 2)

        var exp = exposure
        encoder.setBytes(&exp, length: MemoryLayout<Float>.size, index: 0)

        let w = computePipelineState.threadExecutionWidth
        let h = computePipelineState.maxTotalThreadsPerThreadgroup / w
        let threadsPerThreadgroup = MTLSize(width: w, height: h, depth: 1)
        let threadgroupsPerGrid = MTLSize(width: (inTexture.width + w - 1) / w,
                                          height: (inTexture.height + h - 1) / h,
                                          depth: 1)

        encoder.dispatchThreadgroups(threadgroupsPerGrid, threadsPerThreadgroup: threadsPerThreadgroup)
        encoder.endEncoding()
    }

    func outputImage(from inputImage: CIImage, exposure: Float, ciContext: CIContext) -> CIImage? {
        guard self.lutTexture != nil else { return inputImage }
        let width = Int(inputImage.extent.width)
        let height = Int(inputImage.extent.height)

        guard let commandQueue = device.makeCommandQueue(),
              let commandBuffer = commandQueue.makeCommandBuffer() else { return inputImage }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderWrite, .shaderRead]

        guard let inTexture = device.makeTexture(descriptor: desc),
              let outTexture = device.makeTexture(descriptor: desc) else { return inputImage }

        ciContext.render(inputImage, to: inTexture, commandBuffer: commandBuffer, bounds: inputImage.extent, colorSpace: CGColorSpaceCreateDeviceRGB())

        encode(commandBuffer: commandBuffer, inTexture: inTexture, outTexture: outTexture, exposure: exposure)

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        return CIImage(mtlTexture: outTexture, options: [.colorSpace: CGColorSpaceCreateDeviceRGB()])?.oriented(.downMirrored)
    }
}
