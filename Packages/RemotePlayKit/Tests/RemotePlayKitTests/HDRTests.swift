import CoreVideo
import Foundation
import Testing
@testable import RemotePlayKit

/// HDR request and decode choices. S-019 (next-phase-answers.md 2), H.265 profile_idc (S-016), BT.2020 (S-017).
@Suite("HDR")
struct HDRTests {
    private func dynamicRange(_ spec: LaunchSpec) throws -> String? {
        let bytes = spec.json(handshakeKey: [UInt8](repeating: 1, count: 16))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(bytes.dropLast())) as? [String: Any])
        return object["dynamicRange"] as? String
    }

    @Test func autoFollowsTheDisplayAndNeedsHEVC() throws {
        var s = StreamSettings()
        #expect(s.hdr == .auto)
        #expect(!s.launchSpec(vpn: false, displayHDR: false).hdr)
        let on = s.launchSpec(vpn: false, displayHDR: true)
        #expect(on.hdr && on.ctrlCodec == .hevcHDR)
        #expect(try dynamicRange(on) == "HDR")
        s.codec = .h264
        let avc = s.launchSpec(vpn: false, displayHDR: true)
        #expect(!avc.hdr && avc.ctrlCodec == .h264)
        #expect(try dynamicRange(avc) == "SDR")
    }

    @Test func onAndOffOverrideTheDisplay() {
        var s = StreamSettings()
        s.hdr = .on
        #expect(s.launchSpec(vpn: false, displayHDR: false).ctrlCodec == .hevcHDR)
        s.hdr = .off
        #expect(s.launchSpec(vpn: false, displayHDR: true).ctrlCodec == .hevc)
    }

    @Test func main10ProfileFromSPS() {
        #expect(HEVCNALType.isMain10(sps: Data([0x42, 0x01, 0x01, 0x02, 0x20])))
        #expect(!HEVCNALType.isMain10(sps: Data([0x42, 0x01, 0x01, 0x01, 0x60])))  // Main
        #expect(!HEVCNALType.isMain10(sps: Data([0x40, 0x01, 0x0C, 0x02])))  // a VPS, not an SPS
        #expect(!HEVCNALType.isMain10(sps: Data([0x42, 0x01])))
    }

    @Test func eightBitStreamStaysSDR() throws {
        guard let encoder = try? TestPatternEncoder(width: 320, height: 180, fps: 30, codec: .hevc) else { return }
        let decoder = H264Decoder(codec: .hevc)
        let unit = try encoder.nextAccessUnit()
        let frame = try #require(try decoder.decode(annexB: unit.data, presentationTime: unit.pts))
        #expect(CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(!frame.isHDR)
    }

    /// S-020 H1: the VUI decides, not the request. Main 10 + PQ/BT.2020 → HDR; Main 10 + BT.709 (console HDR off) → SDR.
    @Test(arguments: [(true, true), (false, false)])
    func main10RangeFromVUI(pq: Bool, expectHDR: Bool) throws {
        guard let encoder = try? TestPatternEncoder(width: 320, height: 180, fps: 30, codec: .hevc, main10: true, pq: pq) else { return }
        let decoder = H264Decoder(codec: .hevc)
        let unit = try encoder.nextAccessUnit()
        let frame = try #require(try decoder.decode(annexB: unit.data, presentationTime: unit.pts))
        #expect(CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        #expect(frame.isHDR == expectHDR)
    }

    @Test func bt2020Conversion() {
        let c = RenderMath.YUVConversion.bt2020
        let white = c.rgb(y: 235 / 255, cb: 128 / 255, cr: 128 / 255)
        #expect(abs(white.0 - 1) < 1e-4 && abs(white.1 - 1) < 1e-4 && abs(white.2 - 1) < 1e-4)
        // Pure red: Y' = Kr, Cb' = -Kr / (2(1 - Kb)), Cr' = 0.5, then into video range.
        let (kr, kb): (Float, Float) = (0.2627, 0.0593)
        let y: Float = (16 + 219 * kr) / 255, cb: Float = (128 + 224 * (-kr / (2 * (1 - kb)))) / 255, cr: Float = 240 / 255
        let red = c.rgb(y: y, cb: cb, cr: cr)
        #expect(abs(red.0 - 1) < 1e-3 && abs(red.1) < 1e-3 && abs(red.2) < 1e-3)
    }
}
