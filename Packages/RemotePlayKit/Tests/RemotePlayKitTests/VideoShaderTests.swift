#if canImport(Metal)
import CoreVideo
import Foundation
import Metal
import Testing
@testable import RemotePlayKit

/// Compiles the app's video shaders and draws one NV12 frame offscreen: proves the source builds,
/// the uniform layout matches, and Fit letterboxing leaves black bars.
@Suite("Video shaders on the GPU")
struct VideoShaderTests {
    @Test func nv12RedDrawsRedInsideBlackBars() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }  // no GPU (CI VM): nothing to check
        let library = try device.makeLibrary(source: VideoShaders.source, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "videoVertex")
        d.fragmentFunction = library.makeFunction(name: "yuvFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: d)
        #expect(library.makeFunction(name: "rgbFragment") != nil)
        // The HDR path draws the same shader into a 16-bit float EDR drawable (MetalVideoRenderer.hdrPixelFormat).
        d.colorAttachments[0].pixelFormat = .rgba16Float
        #expect((try? device.makeRenderPipelineState(descriptor: d)) != nil)
        d.colorAttachments[0].pixelFormat = .bgra8Unorm

        // 4×4 NV12, BT.709 pure red: Y 63, Cb 102, Cr 240.
        var made: CVPixelBuffer?
        let attrs = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            for r in 0..<CVPixelBufferGetHeightOfPlane(buffer, plane) {
                for c in 0..<CVPixelBufferGetWidthOfPlane(buffer, plane) {
                    if plane == 0 {
                        base[r * row + c] = 63
                    } else {
                        base[r * row + 2 * c] = 102
                        base[r * row + 2 * c + 1] = 240
                    }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        var refs: [CVMetalTexture] = []
        func texture(_ plane: Int, _ format: MTLPixelFormat) throws -> MTLTexture {
            var ref: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(
                nil, try #require(cache), buffer, nil, format,
                CVPixelBufferGetWidthOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &ref)
            let made = try #require(ref)
            refs.append(made)
            return try #require(CVMetalTextureGetTexture(made))
        }

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        outDesc.usage = [.renderTarget]
        outDesc.storageMode = .shared
        let out = try #require(device.makeTexture(descriptor: outDesc))
        let commands = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = out
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(pipeline)
        // A 2:1 picture in a square: Fit keeps full width, half height.
        var quad = SIMD2<Float>(
            Float(RenderMath.quadScale(video: CGSize(width: 2, height: 1), drawable: CGSize(width: 8, height: 8), mode: .fit).width),
            Float(RenderMath.quadScale(video: CGSize(width: 2, height: 1), drawable: CGSize(width: 8, height: 8), mode: .fit).height))
        encoder.setVertexBytes(&quad, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentTexture(try texture(0, .r8Unorm), index: 0)
        encoder.setFragmentTexture(try texture(1, .rg8Unorm), index: 1)
        var uniforms = RenderMath.YUVConversion.videoRange(bt709: true).shaderUniforms
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()

        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        out.getBytes(&pixels, bytesPerRow: 32, from: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0)
        func rgb(_ x: Int, _ y: Int) -> [UInt8] {
            let i = (y * 8 + x) * 4
            return [pixels[i + 2], pixels[i + 1], pixels[i]]
        }
        let centre = rgb(4, 4)
        #expect(centre[0] > 245 && centre[1] < 10 && centre[2] < 10)
        #expect(rgb(4, 0) == [0, 0, 0])
        #expect(rgb(4, 7) == [0, 0, 0])
    }
}
#endif
