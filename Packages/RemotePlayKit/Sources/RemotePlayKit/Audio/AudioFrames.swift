import Foundation
import AVFoundation

/// Audio header from STREAMINFO (14 bytes): channels, bits, rate BE32, samples per frame BE32, unknown BE32. media.md 4.1.
public struct AudioHeader: Sendable, Equatable {
    public var channels: Int
    public var sampleRate: Int
    public var samplesPerFrame: Int

    /// Opus limits (RFC 6716 2, S-022): 8-48 kHz, at most 120 ms per frame (5,760 samples at 48 kHz).
    /// Up to 8 channels covers 7.1. The console sends 2 ch, 48 kHz, 480 (media.md 4.1).
    static let channelRange = 1...8
    static let sampleRateRange = 8_000...48_000
    static let samplesPerFrameRange = 1...5_760

    /// Nil for a short header or values outside what Opus allows. STREAMINFO can arrive before BANG,
    /// when it can't be authenticated yet (transport.md 6.6), so these come from the network unchecked.
    public init?(_ b: [UInt8]) {
        guard b.count >= 10 else { return nil }
        let channels = Int(b[0]), sampleRate = Int(readBE32(b, 2)), samplesPerFrame = Int(readBE32(b, 6))
        guard Self.channelRange.contains(channels), Self.sampleRateRange.contains(sampleRate),
              Self.samplesPerFrameRange.contains(samplesPerFrame) else { return nil }
        self.channels = channels
        self.sampleRate = sampleRate
        self.samplesPerFrame = samplesPerFrame
    }
}

/// Splits an audio packet's units into Opus frames and drops ones already played, so the redundant
/// copies only fill gaps. Unit info word and redundancy rule: transport.md 7.1, media.md 4.2.
public struct AudioFrameSorter: Sendable {
    private var lastPlayed: UInt16?
    public init() {}

    /// Opus packets to play now, oldest first.
    public mutating func frames(frameIndex: UInt16, unitInfo: UInt32, payload: [UInt8]) -> [[UInt8]] {
        let unitSize = Int(unitInfo >> 8 & 0xFF)
        let fec = Int(unitInfo >> 4 & 0xF)
        let sources = Int(unitInfo & 0xF)
        guard unitSize > 0, payload.count >= unitSize * (sources + fec) else { return [] }
        var byIndex: [UInt16: [UInt8]] = [:]
        for u in 0..<(sources + fec) {
            let unit = Array(payload[u * unitSize..<(u + 1) * unitSize])
            if u < sources {
                byIndex[frameIndex &+ UInt16(u)] = unit
            } else {
                let r = u - sources
                let index = Int(frameIndex) - fec + r
                guard index >= 1 else { continue } // stream start: skip copies below frame 1
                byIndex[UInt16(truncatingIfNeeded: index)] = byIndex[UInt16(truncatingIfNeeded: index)] ?? unit
            }
        }
        let fresh = byIndex.keys
            .filter { i in lastPlayed.map { Int16(bitPattern: i &- $0) > 0 } ?? true }
            .sorted { Int16(bitPattern: $0 &- $1) < 0 }
        if let newest = fresh.last { lastPlayed = newest }
        return fresh.map { byIndex[$0]! }
    }
}

/// Decodes Opus packets with Apple's AudioToolbox (AVAudioConverter), no extra dependency. media.md 4.2.
public final class OpusDecoder {
    public let output: AVAudioFormat
    private let input: AVAudioFormat
    private let converter: AVAudioConverter
    private let samplesPerFrame: AVAudioFrameCount

    public init?(_ header: AudioHeader) {
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(header.sampleRate), mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                               mBytesPerPacket: 0, mFramesPerPacket: UInt32(header.samplesPerFrame), mBytesPerFrame: 0,
                                               mChannelsPerFrame: UInt32(header.channels), mBitsPerChannel: 0, mReserved: 0)
        guard let input = AVAudioFormat(streamDescription: &asbd),
              let output = AVAudioFormat(standardFormatWithSampleRate: Double(header.sampleRate), channels: AVAudioChannelCount(header.channels)),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        self.input = input; self.output = output; self.converter = converter
        samplesPerFrame = AVAudioFrameCount(header.samplesPerFrame)
    }

    /// One Opus packet → PCM (nil if it doesn't decode; padding after the packet is tolerated by Opus).
    public func decode(_ packet: [UInt8]) -> AVAudioPCMBuffer? {
        let compressed = AVAudioCompressedBuffer(format: input, packetCapacity: 1, maximumPacketSize: max(packet.count, 1))
        packet.withUnsafeBytes { compressed.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count) }
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: samplesPerFrame * 2) else { return nil }
        var given = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return compressed
        }
        return status == .error || out.frameLength == 0 ? nil : out
    }
}
