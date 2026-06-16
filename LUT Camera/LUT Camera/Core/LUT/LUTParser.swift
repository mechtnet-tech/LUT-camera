import Foundation
import CoreGraphics
import CoreImage
import UIKit
import Metal

enum LUTParserError: Error {
    case fileNotFound(String)
    case unreadableImage
    case unsupportedLayout(width: Int, height: Int)
    case metalTextureCreationFailed
}

struct LUTParser {
    static func create3DLUT(named name: String, device: MTLDevice, bundle: Bundle = .main) throws -> MTLTexture {
        let cleanName = (name as NSString).deletingPathExtension
        guard let url = bundle.url(forResource: cleanName, withExtension: "png") else {
            throw LUTParserError.fileNotFound(name)
        }

        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw LUTParserError.unreadableImage
        }

        let lutSize = 64
        let dimension = 512

        guard cgImage.width == dimension, cgImage.height == dimension else {
            throw LUTParserError.unsupportedLayout(width: cgImage.width, height: cgImage.height)
        }

        var rawData = [UInt8](repeating: 0, count: dimension * dimension * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &rawData,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: dimension * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw LUTParserError.unreadableImage
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))

        let cubeVolume = lutSize * lutSize * lutSize
        var cubeData = [UInt8](repeating: 0, count: cubeVolume * 4)

        for z in 0..<lutSize {
            let tileX = (z % 8) * lutSize
            let tileY = (z / 8) * lutSize

            for y in 0..<lutSize {
                for x in 0..<lutSize {
                    let srcIndex = ((tileY + y) * dimension + (tileX + x)) * 4
                    let dstIndex = (z * lutSize * lutSize + y * lutSize + x) * 4

                    cubeData[dstIndex] = rawData[srcIndex]
                    cubeData[dstIndex + 1] = rawData[srcIndex + 1]
                    cubeData[dstIndex + 2] = rawData[srcIndex + 2]
                    cubeData[dstIndex + 3] = rawData[srcIndex + 3]
                }
            }
        }

        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba8Unorm
        descriptor.width = lutSize
        descriptor.height = lutSize
        descriptor.depth = lutSize
        descriptor.usage = [.shaderRead]

        guard let lutTexture = device.makeTexture(descriptor: descriptor) else {
            throw LUTParserError.metalTextureCreationFailed
        }

        let region = MTLRegionMake3D(0, 0, 0, lutSize, lutSize, lutSize)
        lutTexture.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: cubeData, bytesPerRow: lutSize * 4, bytesPerImage: lutSize * lutSize * 4)

        return lutTexture
    }
}
