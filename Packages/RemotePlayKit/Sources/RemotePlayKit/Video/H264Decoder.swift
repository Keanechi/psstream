import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

/// A decoded picture plus how long VideoToolbox took. CVPixelBuffer is not Sendable, so this
/// box is only handed between the pipeline's own serial queue and the display renderer.
public struct DecodedFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let presentationTime: CMTime
    public let decodeMs: Double
    /// HDR picture: a 10-bit stream whose SPS VUI says PQ transfer and BT.2020 primaries (S-020 H1). Anything
    /// else, including Main 10 with BT.709 (console HDR off), is shown as SDR.
    public let isHDR: Bool
    /// Set by the app for the latency breakdown: first packet → decoded, and the decode moment on the
    /// CACurrentMediaTime clock (the one Metal present times use).
    public var arrivedToDecodedMs: Double = 0
    public var decodedHostTime: Double = 0
}

public enum VideoError: Error, Equatable {
    case missingParameterSets
    case formatDescription(OSStatus)
    case session(OSStatus)
    case blockBuffer(OSStatus)
    case sampleBuffer(OSStatus)
    case decode(OSStatus)
    case noImage
}

/// Decodes H.264 access units (Annex B) with VideoToolbox, synchronously, one at a time.
/// Not thread-safe: use it from one serial queue. Rebuilds the session when SPS/PPS change.
public final class H264Decoder {
    public let codec: VideoCodec
    private var parameterSets: [Data] = []
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    /// From the current parameter sets' VUI, not from what we asked the console for (S-020 H1).
    private var hdr = false

    /// H.264 or HEVC (the name predates HEVC support).
    public init(codec: VideoCodec = .h264) { self.codec = codec }

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    /// Decodes one access unit. Parameter-set-only units return nil.
    public func decode(annexB data: Data, presentationTime: CMTime) throws -> DecodedFrame? {
        var picture: [Data] = []
        var sets: [UInt8: Data] = [:]
        for nal in AnnexB.split(data) {
            if codec == .h264 {
                switch H264NALType.of(nal) {
                case H264NALType.sps.rawValue, H264NALType.pps.rawValue: sets[H264NALType.of(nal)!] = nal
                case H264NALType.accessUnitDelimiter.rawValue: continue
                default: picture.append(nal)
                }
            } else {
                switch HEVCNALType.of(nal) {
                case HEVCNALType.vps, HEVCNALType.sps, HEVCNALType.pps: sets[HEVCNALType.of(nal)!] = nal
                case HEVCNALType.accessUnitDelimiter: continue
                default: picture.append(nal)
                }
            }
        }
        let needed: [UInt8] = codec == .h264 ? [H264NALType.sps.rawValue, H264NALType.pps.rawValue]
                                             : [HEVCNALType.vps, HEVCNALType.sps, HEVCNALType.pps]
        if needed.allSatisfy({ sets[$0] != nil }) {
            let ordered = needed.map { sets[$0]! }
            if ordered != parameterSets { try configure(ordered) }
        }
        guard !picture.isEmpty else { return nil }
        guard let session, let format else { throw VideoError.missingParameterSets }

        let sample = try Self.makeSampleBuffer(avcc: AVCC.join(picture), format: format, pts: presentationTime)
        let result = DecodeResult()
        let clock = ContinuousClock()
        let start = clock.now
        // No async flag, so the handler runs before this call returns.
        // Synchronous (no async flag, so no reordering or queueing) at 1x real-time priority.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._1xRealTimePlayback], infoFlagsOut: nil) { status, _, image, pts, _ in
            result.status = status
            result.image = image
            result.pts = pts
        }
        let elapsed = start.duration(to: clock.now)
        guard status == noErr else { throw VideoError.decode(status) }
        guard result.status == noErr else { throw VideoError.decode(result.status) }
        guard let image = result.image else { throw VideoError.noImage }
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return DecodedFrame(pixelBuffer: image, presentationTime: result.pts, decodeMs: ms, isHDR: hdr)
    }

    private func configure(_ sets: [Data]) throws {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        let format = try Self.makeFormat(sets, codec: codec)
        // HEVC Main 10 (HDR sessions, S-019 2.2) decodes into 10-bit biplanar buffers; everything else 8-bit.
        let tenBit = codec == .hevc && sets.count == 3 && HEVCNALType.isMain10(sps: sets[1])
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
            // IOSurface-backed and Metal-compatible: the Metal renderer wraps the planes as textures without a copy (ADR 0005).
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var newSession: VTDecompressionSession?
        // Hardware decoder required (falls back to VideoToolbox's default only if that fails).
        let hardware = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: kCFBooleanTrue] as CFDictionary
        var status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: format,
            decoderSpecification: hardware,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )
        if status != noErr {
            status = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
                                                  imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &newSession)
        }
        guard status == noErr, let newSession else { throw VideoError.session(status) }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        parameterSets = sets
        self.format = format
        hdr = tenBit && Self.isPQ(format)
        self.session = newSession
    }

    /// True when the VUI colour description (which CoreMedia copies into the format description, S-016, H.265
    /// Annex E Tables E.3/E.4) says PQ transfer (16) with BT.2020 primaries (9).
    static func isPQ(_ format: CMVideoFormatDescription) -> Bool {
        func ext(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
        return ext(kCMFormatDescriptionExtension_TransferFunction) == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
            && ext(kCMFormatDescriptionExtension_ColorPrimaries) == (kCVImageBufferColorPrimaries_ITU_R_2020 as String)
    }

    /// H.264: SPS, PPS. HEVC: VPS, SPS, PPS.
    static func makeFormat(_ sets: [Data], codec: VideoCodec) throws -> CMVideoFormatDescription {
        var format: CMVideoFormatDescription?
        let copies = sets.map { [UInt8]($0) }
        let pointers = copies.map { copy -> UnsafePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: copy.count)
            p.initialize(from: copy, count: copy.count)
            return UnsafePointer(p)
        }
        defer { pointers.forEach { UnsafeMutablePointer(mutating: $0).deallocate() } }
        let sizes = copies.map(\.count)
        let status = codec == .h264
            ? CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                                                                  parameterSetPointers: pointers, parameterSetSizes: sizes,
                                                                  nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            : CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                                                                  parameterSetPointers: pointers, parameterSetSizes: sizes,
                                                                  nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw VideoError.formatDescription(status) }
        return format
    }

    static func makeSampleBuffer(avcc: Data, format: CMVideoFormatDescription, pts: CMTime) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: avcc.count, flags: 0, blockBufferOut: &block
        )
        guard status == noErr, let block else { throw VideoError.blockBuffer(status) }
        status = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard status == noErr else { throw VideoError.blockBuffer(status) }

        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var size = avcc.count
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        )
        guard status == noErr, let sample else { throw VideoError.sampleBuffer(status) }
        return sample
    }

    /// Wraps a decoded picture for AVSampleBufferDisplayLayer, marked to show immediately
    /// (lowest latency: no presentation-time scheduling).
    public static func displaySampleBuffer(for frame: DecodedFrame) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        var status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: frame.pixelBuffer, formatDescriptionOut: &format
        )
        guard status == noErr, let format else { throw VideoError.formatDescription(status) }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: frame.presentationTime, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: frame.pixelBuffer,
            formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard status == noErr, let sample else { throw VideoError.sampleBuffer(status) }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }
}

/// Written by VideoToolbox's handler, read right after the synchronous call returns.
private final class DecodeResult: @unchecked Sendable {
    var status: OSStatus = noErr
    var image: CVImageBuffer?
    var pts: CMTime = .invalid
}
