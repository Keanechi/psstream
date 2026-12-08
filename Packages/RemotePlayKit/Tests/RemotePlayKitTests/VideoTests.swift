import Foundation
import CoreMedia
import CoreVideo
import Testing
@testable import RemotePlayKit

@Suite("Video: NAL framing")
struct NALTests {
    let sps = Data([0x67, 0x42, 0x00, 0x1F])
    let pps = Data([0x68, 0xCE, 0x3C, 0x80])
    let idr = Data([0x65, 0x88, 0x84, 0x00, 0x10])

    @Test func annexBRoundTrip() {
        let joined = AnnexB.join([sps, pps, idr])
        #expect(AnnexB.split(joined) == [sps, pps, idr])
    }

    @Test func annexBAcceptsThreeByteStartCodes() {
        var stream = Data([0, 0, 1]) + sps
        stream += Data([0, 0, 0, 1]) + pps
        stream += Data([0, 0, 1]) + idr
        #expect(AnnexB.split(stream) == [sps, pps, idr])
    }

    @Test func avccRoundTrip() {
        let joined = AVCC.join([sps, idr])
        #expect(joined.prefix(4) == Data([0, 0, 0, 4]))
        #expect(AVCC.split(joined) == [sps, idr])
    }

    @Test func avccStopsAtTruncatedUnit() {
        var joined = AVCC.join([sps])
        joined += Data([0, 0, 0, 9, 1, 2])
        #expect(AVCC.split(joined) == [sps])
    }

    @Test func nalTypes() {
        #expect(H264NALType.of(sps) == H264NALType.sps.rawValue)
        #expect(H264NALType.of(pps) == H264NALType.pps.rawValue)
        #expect(H264NALType.of(idr) == H264NALType.idr.rawValue)
    }
}

@Suite("Stats: accumulator (UX_SPEC 3.6)")
struct VideoStatsAccumulatorTests {
    @Test func bitrateAndDecodeOverLastSecond() {
        var acc = VideoStatsAccumulator()
        // 60 frames of 20 kB in one second = 9.6 Mb/s.
        for i in 0..<60 {
            acc.recordFrame(bytes: 20_000, decodeMs: 2, at: Double(i) / 60)
        }
        let s = acc.snapshot(at: 59.0 / 60, rttMs: 5)
        #expect(abs(s.bitrateMbps - 9.6) < 0.01)
        #expect(s.decodeMs == 2)
        #expect(s.rttMs == 5)
    }

    @Test func oldFramesFallOutOfTheWindow() {
        var acc = VideoStatsAccumulator()
        acc.recordFrame(bytes: 1_000_000, decodeMs: 30, at: 0)
        acc.recordFrame(bytes: 1_000, decodeMs: 1, at: 5)
        let s = acc.snapshot(at: 5, rttMs: 0)
        #expect(s.decodeMs == 1)
        #expect(s.bitrateMbps < 0.01)
    }

    @Test func recentDropsUseTwoSecondsButTotalKeepsCounting() {
        var acc = VideoStatsAccumulator()
        acc.recordDrop(at: 0)
        acc.recordDrop(at: 1)
        acc.recordDrop(at: 2.5)
        let s = acc.snapshot(at: 2.5, rttMs: 0)
        #expect(s.droppedFrames == 3)
        #expect(s.recentDrops == 2)
        #expect(s.dropsLevel == .warning)
    }
}

@Suite("Video: VideoToolbox loopback")
struct LoopbackTests {
    /// Encodes the test pattern and decodes it again through the same path real packets will take.
    /// Needs a VideoToolbox H.264 encoder, so it runs on a Mac (swift test), not on Linux.
    @Test func encodeThenDecode() throws {
        let encoder = try TestPatternEncoder(width: 640, height: 360, fps: 30)
        let decoder = H264Decoder()
        var decoded = 0
        for i in 0..<10 {
            let unit = try encoder.nextAccessUnit()
            if i == 0 {
                #expect(unit.isKeyframe)
                let types = AnnexB.split(unit.data).compactMap(H264NALType.of)
                #expect(Array(types.prefix(2)) == [H264NALType.sps.rawValue, H264NALType.pps.rawValue])
            }
            if let frame = try decoder.decode(annexB: unit.data, presentationTime: unit.pts) {
                #expect(CVPixelBufferGetWidth(frame.pixelBuffer) == 640)
                #expect(CVPixelBufferGetHeight(frame.pixelBuffer) == 360)
                #expect(frame.decodeMs >= 0)
                _ = try H264Decoder.displaySampleBuffer(for: frame)
                decoded += 1
            }
        }
        #expect(decoded == 10)
    }

    /// HEVC through the same path: VPS/SPS/PPS in front of keyframes, hardware decode. (Skips if this
    /// Mac has no HEVC encoder.)
    @Test func hevcEncodeThenDecode() throws {
        guard let encoder = try? TestPatternEncoder(width: 640, height: 360, fps: 30, codec: .hevc) else { return }
        let decoder = H264Decoder(codec: .hevc)
        var decoded = 0
        for i in 0..<10 {
            let unit = try encoder.nextAccessUnit()
            if i == 0 {
                let types = AnnexB.split(unit.data).compactMap(HEVCNALType.of)
                #expect(Array(types.prefix(3)) == [HEVCNALType.vps, HEVCNALType.sps, HEVCNALType.pps])
            }
            if let frame = try decoder.decode(annexB: unit.data, presentationTime: unit.pts) {
                #expect(CVPixelBufferGetWidth(frame.pixelBuffer) == 640)
                decoded += 1
            }
        }
        #expect(decoded == 10)
    }

    @Test func decodeWithoutParameterSetsThrows() {
        let decoder = H264Decoder()
        #expect(throws: VideoError.missingParameterSets) {
            _ = try decoder.decode(annexB: AnnexB.join([Data([0x65, 0x88])]), presentationTime: .zero)
        }
    }
}

@Suite("In-band parameter sets")
struct InBandParameterSetTests {
    @Test func detectsSPSPerCodec() {
        let sc: [UInt8] = [0, 0, 0, 1]
        let h264Key = sc + [0x67, 0x42] + sc + [0x68, 0xce] + sc + [0x65, 0x88]
        let h264P = sc + [0x41, 0x9a]
        #expect(AnnexB.hasParameterSets(h264Key, codec: .h264))
        #expect(!AnnexB.hasParameterSets(h264P, codec: .h264))
        let hevcKey = sc + [0x40, 0x01] + sc + [0x42, 0x01] + sc + [0x44, 0x01] + sc + [0x26, 0x01]
        let hevcP = sc + [0x02, 0x01]
        #expect(AnnexB.hasParameterSets(hevcKey, codec: .hevc))
        #expect(!AnnexB.hasParameterSets(hevcP, codec: .hevc))
        #expect(AnnexB.isKeyframe(h264Key, codec: .h264) && !AnnexB.isKeyframe(h264P, codec: .h264))
        #expect(AnnexB.isKeyframe(hevcKey, codec: .hevc) && !AnnexB.isKeyframe(hevcP, codec: .hevc))
    }
}
