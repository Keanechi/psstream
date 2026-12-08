import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import VideoToolbox

/// Draws a moving test pattern and encodes it to H.264 Annex B access units with VideoToolbox.
/// It stands in for the console until real video packets can be received (M4, after captures),
/// so the decode → display path and the stats are real today. Use from one serial queue.
public final class TestPatternEncoder {
    public let width: Int
    public let height: Int
    public let fps: Int
    private var session: VTCompressionSession?
    private var frameIndex: Int64 = 0

    public let codec: VideoCodec

    public init(
        width: Int = 1280,
        height: Int = 720,
        fps: Int = 60,
        bitrate: Int = 10_000_000,
        codec: VideoCodec = .h264,
        main10: Bool = false,
        pq: Bool = false
    ) throws {
        self.codec = codec
        self.width = width
        self.height = height
        self.fps = fps
        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width), height: Int32(height),
            codecType: codec == .h264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &newSession
        )
        guard status == noErr, let newSession else { throw VideoError.session(status) }
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        let hevcProfile = main10 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
        let profile = codec == .h264 ? kVTProfileLevel_H264_Main_AutoLevel : hevcProfile
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_ProfileLevel, value: profile)
        // HDR tests: colour info goes into the SPS VUI. PQ + BT.2020 like an HDR session, else BT.709.
        let colour: [(CFString, CFString)] = [
            (kVTCompressionPropertyKey_ColorPrimaries, pq ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2),
            (kVTCompressionPropertyKey_TransferFunction, pq ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : kCVImageBufferTransferFunction_ITU_R_709_2),
            (kVTCompressionPropertyKey_YCbCrMatrix, pq ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2),
        ]
        for (key, value) in colour { VTSessionSetProperty(newSession, key: key, value: value) }
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 2))
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTCompressionSessionPrepareToEncodeFrames(newSession)
        session = newSession
    }

    deinit {
        if let session { VTCompressionSessionInvalidate(session) }
    }

    public var currentPresentationTime: CMTime { CMTime(value: frameIndex, timescale: CMTimeScale(fps)) }

    /// Draws and encodes the next frame. Keyframes carry SPS and PPS in front, like a live stream.
    public func nextAccessUnit() throws -> (data: Data, pts: CMTime, isKeyframe: Bool) {
        guard let session else { throw VideoError.session(-1) }
        let pts = currentPresentationTime
        let pixels = try drawFrame(index: frameIndex)
        frameIndex += 1

        let result = EncodeResult()
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: pixels, presentationTimeStamp: pts,
            duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            frameProperties: nil, infoFlagsOut: nil
        ) { status, _, sample in
            result.status = status
            result.sample = sample
        }
        guard status == noErr else { throw VideoError.session(status) }
        // Flush so the handler has run before we read the result. Costs a little latency; fine for a test source.
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: pts)
        guard result.status == noErr, let sample = result.sample else { throw VideoError.session(result.status) }
        return try Self.annexB(from: sample, pts: pts, codec: codec)
    }

    static func annexB(from sample: CMSampleBuffer, pts: CMTime, codec: VideoCodec = .h264) throws -> (data: Data, pts: CMTime, isKeyframe: Bool) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { throw VideoError.noImage }
        let length = CMBlockBufferGetDataLength(block)
        var avcc = Data(count: length)
        let status = avcc.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        guard status == noErr else { throw VideoError.blockBuffer(status) }

        var units = AVCC.split(avcc)
        let keyframe = isKeyframe(sample)
        if keyframe, let format = CMSampleBufferGetFormatDescription(sample) {
            units.insert(contentsOf: parameterSets(format, codec: codec), at: 0)
        }
        return (AnnexB.join(units), pts, keyframe)
    }

    static func isKeyframe(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        return (first[kCMSampleAttachmentKey_NotSync] as? Bool) != true
    }

    static func parameterSets(_ format: CMFormatDescription, codec: VideoCodec = .h264) -> [Data] {
        let get = codec == .h264 ? CMVideoFormatDescriptionGetH264ParameterSetAtIndex : CMVideoFormatDescriptionGetHEVCParameterSetAtIndex
        var count = 0
        _ = get(format, 0, nil, nil, &count, nil)
        var sets: [Data] = []
        for i in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = get(format, i, &pointer, &size, nil, nil)
            if status == noErr, let pointer { sets.append(Data(bytes: pointer, count: size)) }
        }
        return sets
    }

    // MARK: Drawing

    private static let bars: [(CGFloat, CGFloat, CGFloat)] = [
        (0.75, 0.75, 0.75), (0.75, 0.75, 0), (0, 0.75, 0.75), (0, 0.75, 0),
        (0.75, 0, 0.75), (0.75, 0, 0), (0, 0, 0.75),
    ]

    /// Colour bars, a bar sweeping once every 2 s, and the frame number as a row of binary blocks,
    /// so stutter and dropped frames are visible by eye.
    private func drawFrame(index: Int64) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else { throw VideoError.noImage }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw VideoError.noImage }

        let w = CGFloat(width), h = CGFloat(height)
        // CoreGraphics' origin is bottom-left: the bars fill the top 75%.
        let barWidth = w / CGFloat(Self.bars.count)
        for (i, c) in Self.bars.enumerated() {
            context.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            context.fill(CGRect(x: CGFloat(i) * barWidth, y: h * 0.25, width: barWidth + 1, height: h * 0.75))
        }
        context.setFillColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.25))

        let phase = CGFloat(index % Int64(fps * 2)) / CGFloat(fps * 2)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: phase * w - 6, y: 0, width: 12, height: h * 0.25))

        // Frame number, 16 bits, most significant on the left.
        let block = h * 0.04
        let rowWidth = block * 16 * 1.25
        for bit in 0..<16 {
            let on = (index >> Int64(15 - bit)) & 1 == 1
            context.setFillColor(red: on ? 0.36 : 0.2, green: on ? 0.89 : 0.2, blue: on ? 0.71 : 0.2, alpha: 1)
            context.fill(CGRect(x: (w - rowWidth) / 2 + CGFloat(bit) * block * 1.25, y: h * 0.25 + h * 0.33, width: block, height: block))
        }
        return buffer
    }
}

private final class EncodeResult: @unchecked Sendable {
    var status: OSStatus = noErr
    var sample: CMSampleBuffer?
}
