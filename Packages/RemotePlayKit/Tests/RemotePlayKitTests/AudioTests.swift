import Foundation
import AVFoundation
import Testing
@testable import RemotePlayKit

@Suite("Audio: units, redundancy, Opus")
struct AudioTests {
    /// unit info: size 15..8, fec 7..4, sources 3..0. media.md 4.2.
    static func info(size: Int, fec: Int, sources: Int) -> UInt32 { UInt32(size << 8 | fec << 4 | sources) }

    @Test func headerFromStreamInfo() {
        let h = AudioHeader([2, 16, 0, 0, 0xBB, 0x80, 0, 0, 1, 0xE0, 0, 0, 0, 1])
        #expect(h == AudioHeader([2, 16] + be(UInt32(48_000)) + be(UInt32(480)) + [0, 0, 0, 1]))
        #expect(h?.channels == 2 && h?.sampleRate == 48_000 && h?.samplesPerFrame == 480)
    }

    /// Out-of-range headers are refused, so nothing downstream sizes a buffer from them (S-022).
    @Test func headerRejectsValuesOpusCantHave() {
        func header(_ ch: UInt8, _ rate: UInt32, _ spf: UInt32) -> AudioHeader? { AudioHeader([ch, 16] + be(rate) + be(spf) + [0, 0, 0, 1]) }
        #expect(header(2, 48_000, 480) != nil)
        #expect(header(8, 8_000, 5_760) != nil)
        #expect(header(0, 48_000, 480) == nil)
        #expect(header(9, 48_000, 480) == nil)
        #expect(header(2, 0, 480) == nil)
        #expect(header(2, 96_000, 480) == nil)
        #expect(header(2, 48_000, 0) == nil)
        #expect(header(2, 48_000, 5_761) == nil)
        #expect(header(2, 48_000, .max) == nil)
        #expect(AudioHeader([2, 16, 0, 0, 0xBB]) == nil)
    }

    @Test func redundancyFillsGapsOnly() {
        var sorter = AudioFrameSorter()
        // Packet for frame 5: one source (frame 5) + one redundant copy (frame 4).
        let p5 = [UInt8](repeating: 5, count: 4) + [UInt8](repeating: 4, count: 4)
        #expect(sorter.frames(frameIndex: 5, unitInfo: Self.info(size: 4, fec: 1, sources: 1), payload: p5) == [[4, 4, 4, 4], [5, 5, 5, 5]])
        // Frame 6 lost; packet 7 carries frame 7 + copy of 6.
        let p7 = [UInt8](repeating: 7, count: 4) + [UInt8](repeating: 6, count: 4)
        #expect(sorter.frames(frameIndex: 7, unitInfo: Self.info(size: 4, fec: 1, sources: 1), payload: p7) == [[6, 6, 6, 6], [7, 7, 7, 7]])
        // A duplicate of 7 plays nothing.
        #expect(sorter.frames(frameIndex: 7, unitInfo: Self.info(size: 4, fec: 1, sources: 1), payload: p7).isEmpty)
    }

    @Test func skipsCopiesBelowFrameOne() {
        var sorter = AudioFrameSorter()
        let p = [UInt8](repeating: 1, count: 2) + [UInt8](repeating: 0, count: 2)
        #expect(sorter.frames(frameIndex: 1, unitInfo: Self.info(size: 2, fec: 1, sources: 1), payload: p) == [[1, 1]])
    }

    @Test func opusRoundTrip() throws {
        let header = try #require(AudioHeader([2, 16] + be(UInt32(48_000)) + be(UInt32(480)) + [0, 0, 0, 1]))
        let decoder = try #require(OpusDecoder(header))
        // Encode one 10 ms frame with Apple's encoder, then decode it.
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: 480, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        let opus = try #require(AVAudioFormat(streamDescription: &asbd))
        let encoder = try #require(AVAudioConverter(from: decoder.output, to: opus))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: decoder.output, frameCapacity: 480))
        pcm.frameLength = 480
        for i in 0..<480 { pcm.floatChannelData![0][i] = sin(Float(i) / 8) / 2; pcm.floatChannelData![1][i] = pcm.floatChannelData![0][i] }
        let packet = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: 1500)
        var fed = false
        _ = encoder.convert(to: packet, error: nil) { _, s in if fed { s.pointee = .noDataNow; return nil }; fed = true; s.pointee = .haveData; return pcm }
        let bytes = Array(UnsafeBufferPointer(start: packet.data.assumingMemoryBound(to: UInt8.self), count: Int(packet.byteLength)))
        #expect(!bytes.isEmpty)
        let out = decoder.decode(bytes)
        #expect(out != nil && out!.frameLength > 0)
    }
}
