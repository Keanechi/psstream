import Foundation
import CoreVideo
import Metal
#if canImport(MetalFX) && !targetEnvironment(simulator)
import MetalFX
#endif
import QuartzCore
import RemotePlayKit

/// Draws decoded frames into a CAMetalLayer (docs/decisions/0005-metal-video-path.md).
///
/// Decode hands frames over with `submit` from the video queue; a CAMetalDisplayLink on its own render
/// thread (MetalVideoView) calls `draw` every refresh with a ready drawable and shows the newest frame
/// (older ones count as dropped at present). Nothing here runs on the main thread, so a UI stall can't
/// hold a frame back. Planes are wrapped as Metal textures through a CVMetalTextureCache, no copy.
/// @unchecked Sendable: `slot` and `timing` lock themselves; everything else is only touched under
/// `drawLock` (draw and reset), which also keeps two render loops from drawing at once during a view swap.
final class MetalVideoRenderer: @unchecked Sendable {
    /// Nil where Metal isn't available (then the AVSampleBufferDisplayLayer path is used).
    static let shared: MetalVideoRenderer? = MetalVideoRenderer()

    let slot = LatestFrameSlot<DecodedFrame>()
    private let timing = Timing()

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let yuvPipeline: MTLRenderPipelineState
    /// Same YUV shader, writing PQ-coded BT.2020 into a 16-bit float drawable (HDR frames).
    private let hdrPipeline: MTLRenderPipelineState
    private let rgbPipeline: MTLRenderPipelineState
    private var cache: CVMetalTextureCache?
    private let upscalingSupported: Bool

    private let drawLock = NSLock()
    // Under drawLock.
    private var lastFrame: DecodedFrame?
    #if canImport(MetalFX) && !targetEnvironment(simulator)
    private var scaler: MTLFXSpatialScaler?
    private var scalerSize: (input: CGSize, output: CGSize) = (.zero, .zero)
    private var rgbTexture: MTLTexture?
    private var upscaledTexture: MTLTexture?
    #endif

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            // Compiled at first use from source, so building the app needs no separate Metal toolchain.
            let library = try? device.makeLibrary(source: VideoShaders.source, options: nil),
            let vertex = library.makeFunction(name: "videoVertex"),
            let yuv = library.makeFunction(name: "yuvFragment"),
            let rgb = library.makeFunction(name: "rgbFragment")
        else { return nil }
        func pipeline(_ fragment: MTLFunction, format: MTLPixelFormat = Self.pixelFormat) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertex
            d.fragmentFunction = fragment
            d.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let yuvPipeline = pipeline(yuv), let rgbPipeline = pipeline(rgb),
            let hdrPipeline = pipeline(yuv, format: Self.hdrPixelFormat)
        else { return nil }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess else { return nil }
        self.device = device
        self.queue = queue
        self.yuvPipeline = yuvPipeline
        self.hdrPipeline = hdrPipeline
        self.rgbPipeline = rgbPipeline
        self.cache = cache
        #if canImport(MetalFX) && !targetEnvironment(simulator)
        upscalingSupported = MTLFXSpatialScalerDescriptor.supportsDevice(device)
        #else
        upscalingSupported = false
        #endif
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    static let hdrPixelFormat = MTLPixelFormat.rgba16Float

    /// EDR output for HDR frames: the shader writes PQ-coded values and the ITU-R 2100 PQ colour space
    /// lets the system map them to the display's headroom. SDR frames go back to plain 8-bit.
    private static func setHDR(_ hdr: Bool, on layer: CAMetalLayer) {
        layer.pixelFormat = hdr ? hdrPixelFormat : pixelFormat
        layer.colorspace = hdr ? CGColorSpace(name: CGColorSpace.itur_2100_PQ) : nil
        layer.wantsExtendedDynamicRangeContent = hdr
    }

    func configure(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = Self.pixelFormat
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.presentsWithTransaction = false
        layer.allowsNextDrawableTimeout = true
    }

    /// From the decode queue. Never blocks on the GPU.
    func submit(_ frame: DecodedFrame) { slot.put(frame) }

    /// A new stream: forget the old picture.
    func reset() {
        slot.reset()
        drawLock.withLock { lastFrame = nil }
    }

    var renderMs: Double { timing.renderMs }

    /// One display refresh, on the render thread. `redraw`: the layer changed size or settings, draw the last
    /// frame again even if no new one came. Returns true if the next refresh must redraw (the layer just
    /// switched between SDR and HDR, so this drawable has the old format and is skipped).
    func draw(into drawable: CAMetalDrawable, layer: CAMetalLayer, scaling: ScalingMode, upscaling: AutoSwitch, redraw: Bool)
        -> Bool
    {
        drawLock.withLock { drawLocked(into: drawable, layer: layer, scaling: scaling, upscaling: upscaling, redraw: redraw) }
    }

    private func drawLocked(
        into drawable: CAMetalDrawable, layer: CAMetalLayer, scaling: ScalingMode, upscaling: AutoSwitch, redraw: Bool
    ) -> Bool {
        let frame: DecodedFrame
        var isNew = false
        if let new = slot.take() {
            frame = new
            lastFrame = new
            isNew = true
        } else if redraw, let last = lastFrame {
            frame = last
        } else {
            return false
        }
        let drawableSize = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        guard drawableSize.width > 0, drawableSize.height > 0, let cache else { return false }
        let hdr = frame.isHDR
        if (drawable.texture.pixelFormat == Self.hdrPixelFormat) != hdr {
            if (layer.pixelFormat == Self.hdrPixelFormat) != hdr { Self.setHDR(hdr, on: layer) }
            return true
        }
        let buffer = frame.pixelBuffer
        let videoSize = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard let planes = Self.textures(buffer, cache: cache), let commands = queue.makeCommandBuffer() else { return false }

        let presented = RenderMath.presentedSize(video: videoSize, drawable: drawableSize, mode: scaling)
        let capped = CGSize(width: min(presented.width, 4096), height: min(presented.height, 4096))
        var quad = Self.float2(RenderMath.quadScale(video: videoSize, drawable: drawableSize, mode: scaling))
        var uniforms = hdr ? RenderMath.YUVConversion.bt2020.shaderUniforms : Self.uniforms(for: buffer)

        #if canImport(MetalFX) && !targetEnvironment(simulator)
        // ponytail: MetalFX runs on the 8-bit SDR path only; an HDR scaler (16-bit textures, .hdr mode) when wanted.
        let upscaler =
            !hdr && RenderMath.shouldUpscale(upscaling, video: videoSize, presented: capped, supported: upscalingSupported)
            ? scaler(input: videoSize, output: capped) : nil
        #else
        let upscaler: Upscaler? = nil
        #endif
        if let upscaler {
            // Pass 1: YUV → RGB at stream size. Pass 2: MetalFX spatial upscale. Pass 3: place it.
            var full = SIMD2<Float>(1, 1)
            encode(commands, target: upscaler.input, pipeline: yuvPipeline, quad: &full) { encoder in
                encoder.setFragmentTexture(planes.luma, index: 0)
                encoder.setFragmentTexture(planes.chroma, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
            }
            upscaler.encode(commands, input: videoSize)
            encode(commands, target: drawable.texture, pipeline: rgbPipeline, quad: &quad) { encoder in
                encoder.setFragmentTexture(upscaler.output, index: 0)
            }
        } else {
            encode(commands, target: drawable.texture, pipeline: hdr ? hdrPipeline : yuvPipeline, quad: &quad) { encoder in
                encoder.setFragmentTexture(planes.luma, index: 0)
                encoder.setFragmentTexture(planes.chroma, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
            }
        }
        #if !targetEnvironment(simulator)  // no present handlers in the simulator SDK
        // Only a frame's first showing counts; redraws of the last frame would skew the numbers.
        if isNew, frame.decodedHostTime > 0 {
            // Present time is on the CACurrentMediaTime clock, like decodedHostTime. 0 = never shown.
            let decodedAt = frame.decodedHostTime, pipelineMs = frame.arrivedToDecodedMs
            drawable.addPresentedHandler { shown in
                guard shown.presentedTime > 0 else { return }
                let presentMs = (shown.presentedTime - decodedAt) * 1000
                LatencyProbe.shared.record(.present, ms: presentMs)
                LatencyProbe.shared.record(.total, ms: pipelineMs + presentMs)
            }
        }
        #endif
        commands.present(drawable)
        let timing = self.timing
        // The CVMetalTextures must live until the GPU is done with the planes.
        nonisolated(unsafe) let keep = planes
        commands.addCompletedHandler { done in
            _ = keep
            timing.record(gpuMs: (done.gpuEndTime - done.gpuStartTime) * 1000)
        }
        commands.commit()
        return false
    }

    private func encode(
        _ commands: MTLCommandBuffer, target: MTLTexture, pipeline: MTLRenderPipelineState, quad: inout SIMD2<Float>,
        bind: (MTLRenderCommandEncoder) -> Void
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        bind(encoder)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
    }

    #if canImport(MetalFX) && !targetEnvironment(simulator)
    /// MetalFX spatial scaler plus its RGB input and output textures.
    private struct Upscaler {
        let scaler: MTLFXSpatialScaler
        let input: MTLTexture
        let output: MTLTexture

        func encode(_ commands: MTLCommandBuffer, input size: CGSize) {
            scaler.colorTexture = input
            scaler.outputTexture = output
            scaler.inputContentWidth = Int(size.width)
            scaler.inputContentHeight = Int(size.height)
            scaler.encode(commandBuffer: commands)
        }
    }

    /// Builds (or reuses) the MetalFX scaler and its two textures for these sizes.
    private func scaler(input: CGSize, output: CGSize) -> Upscaler? {
        if let scaler, let rgbTexture, let upscaledTexture, scalerSize.input == input, scalerSize.output == output {
            return Upscaler(scaler: scaler, input: rgbTexture, output: upscaledTexture)
        }
        scaler = nil
        let d = MTLFXSpatialScalerDescriptor()
        d.inputWidth = Int(input.width)
        d.inputHeight = Int(input.height)
        d.outputWidth = Int(output.width)
        d.outputHeight = Int(output.height)
        d.colorTextureFormat = Self.pixelFormat
        d.outputTextureFormat = Self.pixelFormat
        d.colorProcessingMode = .perceptual
        guard let made = d.makeSpatialScaler(device: device) else { return nil }
        let rgbDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: d.inputWidth, height: d.inputHeight, mipmapped: false)
        rgbDesc.usage = made.colorTextureUsage.union(.renderTarget)
        rgbDesc.storageMode = .private
        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: d.outputWidth, height: d.outputHeight, mipmapped: false)
        outDesc.usage = made.outputTextureUsage.union(.shaderRead)
        outDesc.storageMode = .private
        guard let rgb = device.makeTexture(descriptor: rgbDesc), let out = device.makeTexture(descriptor: outDesc) else { return nil }
        rgbTexture = rgb
        upscaledTexture = out
        scaler = made
        scalerSize = (input, output)
        return Upscaler(scaler: made, input: rgb, output: out)
    }
    #else
    /// No MetalFX here (simulator): never built, so the plain bilinear path always runs.
    private struct Upscaler {
        let input: MTLTexture
        let output: MTLTexture
        func encode(_ commands: MTLCommandBuffer, input size: CGSize) {}
    }
    #endif

    private struct Planes {
        let luma: MTLTexture
        let chroma: MTLTexture
        let refs: [CVMetalTexture]
    }

    /// Wraps both planes of a 4:2:0 biplanar buffer. 10-bit (HDR) planes map to 16-bit unorm textures.
    private static func textures(_ buffer: CVPixelBuffer, cache: CVMetalTextureCache) -> Planes? {
        let tenBit = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let formats: [MTLPixelFormat] = tenBit ? [.r16Unorm, .rg16Unorm] : [.r8Unorm, .rg8Unorm]
        var textures: [MTLTexture] = []
        var refs: [CVMetalTexture] = []
        for plane in 0..<2 {
            var ref: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, buffer, nil, formats[plane],
                CVPixelBufferGetWidthOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &ref)
            guard status == kCVReturnSuccess, let ref, let texture = CVMetalTextureGetTexture(ref) else { return nil }
            textures.append(texture)
            refs.append(ref)
        }
        return Planes(luma: textures[0], chroma: textures[1], refs: refs)
    }

    /// The float3x3 + 2 × float3 the shader reads, each column padded to 16 bytes. BT.709 if the
    /// stream says so (VUI → buffer attachment), otherwise BT.601 as the launch spec asks for.
    private static func uniforms(for buffer: CVPixelBuffer) -> [Float] {
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        // BT.2020 without PQ (e.g. HLG) is shown as SDR now (S-020 H1), but still needs the 2020 matrix (S-017).
        if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String) { return RenderMath.YUVConversion.bt2020.shaderUniforms }
        return RenderMath.YUVConversion.videoRange(bt709: matrix == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)).shaderUniforms
    }

    private static func float2(_ size: CGSize) -> SIMD2<Float> { SIMD2(Float(size.width), Float(size.height)) }

    /// GPU render time, averaged a little so the overlay doesn't flicker.
    private final class Timing: @unchecked Sendable {
        private let lock = NSLock()
        private var average = 0.0
        func record(gpuMs: Double) {
            guard gpuMs.isFinite, gpuMs >= 0 else { return }
            lock.withLock { average = average == 0 ? gpuMs : average * 0.9 + gpuMs * 0.1 }
        }
        var renderMs: Double { lock.withLock { average } }
    }
}
