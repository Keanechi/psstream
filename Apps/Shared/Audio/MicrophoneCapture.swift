import AVFoundation
import Foundation
import RemotePlayKit

/// Captures the microphone with AVAudioEngine, resamples to 48 kHz mono and encodes 10 ms Opus frames of
/// exactly 40 bytes (S-019 4.2). @unchecked Sendable: mutable state is only touched on `queue`.
final class MicrophoneCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.keanechi.psstream.mic", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private var encoder: OpusEncoder?
    private var resampler: AVAudioConverter?
    private var pending: [Float] = []
    private var running = false

    /// Asks for microphone access if needed. True when granted.
    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Starts capturing; `onFrame` gets each 40-byte Opus frame on the mic queue.
    func start(onFrame: @escaping @Sendable ([UInt8]) -> Void) {
        queue.async { [self] in
            guard !running, AVAudioApplication.shared.recordPermission == .granted, let encoder = OpusEncoder() else { return }
            self.encoder = encoder
            AudioPlayer.activateSession(recording: true)
            let input = engine.inputNode
            // On any failure below, put the session back to plain playback (no idle voice processing).
            func fail(_ why: String) {
                print("[psstream] mic: \(why)")
                AudioPlayer.activateSession(recording: false)
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, let resampler = AVAudioConverter(from: format, to: encoder.input) else {
                return fail("no usable input format")
            }
            self.resampler = resampler
            input.installTap(onBus: 0, bufferSize: 480, format: format) { [weak self] buffer, _ in
                nonisolated(unsafe) let buffer = buffer
                self?.queue.async { self?.consume(buffer, onFrame: onFrame) }
            }
            do {
                try engine.start()
                running = true
            } catch {
                input.removeTap(onBus: 0)
                fail("\(error)")
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
            pending.removeAll()
            resampler = nil
            encoder = nil
        }
    }

    private func consume(_ buffer: AVAudioPCMBuffer, onFrame: @Sendable ([UInt8]) -> Void) {
        guard running, let resampler, let encoder else { return }
        let ratio = Microphone.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: encoder.input, frameCapacity: capacity) else { return }
        var given = false
        _ = resampler.convert(to: out, error: nil) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return buffer
        }
        guard let samples = out.floatChannelData?[0] else { return }
        pending += UnsafeBufferPointer(start: samples, count: Int(out.frameLength))
        while pending.count >= Microphone.samplesPerFrame {
            let chunk = Array(pending.prefix(Microphone.samplesPerFrame))
            pending.removeFirst(Microphone.samplesPerFrame)
            // Frames that aren't exactly 40 bytes are dropped, as the spec says (S-019 4.2).
            if let frame = encoder.encode(chunk) { onFrame(frame) }
        }
    }
}
