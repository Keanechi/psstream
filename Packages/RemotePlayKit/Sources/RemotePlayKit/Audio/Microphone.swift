import AVFAudio
import Foundation

/// Microphone audio for the console. Spec: S-019 (next-phase-answers.md 4).
public enum Microphone {
    /// Every Opus frame must be exactly this long; others are not sent. 32 kb/s CBR at 480 samples. S-019 4.2.
    public static let frameBytes = 40
    public static let samplesPerFrame = 480
    public static let sampleRate = 48_000.0

    /// Byte 2 of ctrl 0x0036 (`00 01 xx 59`) that means muted; `00` means live. S-019 4.1, resolved by S-020 M-MIC1.
    public static let mutedByte: UInt8 = 0x01
    static func toggle(muted: Bool) -> [UInt8] { [0x00, 0x01, muted ? mutedByte : mutedByte ^ 0x01, 0x59] }
}

/// Apple's built-in Opus encoder: 48 kHz mono, constant 32 kb/s, one 10 ms frame per call.
public final class OpusEncoder {
    public let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter

    public init?() {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Microphone.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(Microphone.samplesPerFrame), mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        guard let output = AVAudioFormat(streamDescription: &asbd),
            let input = AVAudioFormat(standardFormatWithSampleRate: Microphone.sampleRate, channels: 1),
            let converter = AVAudioConverter(from: input, to: output)
        else { return nil }
        converter.bitRate = 32_000
        converter.bitRateStrategy = AVAudioBitRateStrategy_Constant
        self.input = input
        self.output = output
        self.converter = converter
    }

    /// 480 samples in, one Opus frame out. Nil unless it is exactly `Microphone.frameBytes` long (S-019 4.2).
    public func encode(_ samples: [Float]) -> [UInt8]? {
        guard samples.count == Microphone.samplesPerFrame,
            let pcm = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = pcm.floatChannelData?[0]
        else { return nil }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        let packet = AVAudioCompressedBuffer(format: output, packetCapacity: 1, maximumPacketSize: 1500)
        var given = false
        var error: NSError?
        let status = converter.convert(to: packet, error: &error) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return pcm
        }
        guard status != .error, packet.packetCount == 1, Int(packet.byteLength) == Microphone.frameBytes else { return nil }
        return Array(UnsafeBufferPointer(start: packet.data.assumingMemoryBound(to: UInt8.self), count: Microphone.frameBytes))
    }
}

/// Builds the plain (not yet encrypted) mic packets: PS5 layout, 20-byte header + three frames. S-019 4.3.
struct MicPacketizer {
    private var packetIndex: UInt16 = 0
    private var oneAgo: [UInt8]?
    private var twoAgo: [UInt8]?

    /// Unit info word: index 0, total units − 1 = 2, low 16 bits 10273 (meaning uncertain, fixed). S-019 4.3.
    static let unitInfo: UInt32 = 0x0002_2821
    static let headerSize = 20

    /// (header with MAC and key position zeroed, 120-byte payload: new, two-ago, one-ago). Nil for a wrong-size frame.
    mutating func next(_ frame: [UInt8]) -> (header: [UInt8], payload: [UInt8])? {
        guard frame.count == Microphone.frameBytes else { return nil }
        let two = twoAgo ?? frame, one = oneAgo ?? frame
        let header = [0x03] + be(packetIndex) + be(packetIndex &+ 1) + be(Self.unitInfo) + [5] + [0, 0, 0, 0] + [0, 0, 0, 0] + [0, 0]
        packetIndex &+= 1
        twoAgo = one
        oneAgo = frame
        return (header, frame + two + one)
    }
}
