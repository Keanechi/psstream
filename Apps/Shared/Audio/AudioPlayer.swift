import Foundation
import AVFoundation
import RemotePlayKit

/// Plays the console's Opus audio: decode on one serial queue, schedule on an AVAudioPlayerNode.
///
/// A `PlayoutGate` holds playback until ~30 ms is queued (and again after the queue runs dry, buffering a
/// little more each time so regular network hitches stop reaching the speaker), caps the queue and drops the rest, so audio neither crackles at the start nor drifts behind the
/// picture. The first buffer after silence is faded in so starting or resuming doesn't click.
/// @unchecked Sendable: all mutable state is touched only on `queue`.
final class AudioPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.keanechi.psstream.audio", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var decoder: OpusDecoder?
    private var header: AudioHeader?
    private var gate = PlayoutGate()  // starts at 3 × 10 ms, grows on dry-outs up to 8 × 10 ms
    /// Bumped whenever the node is stopped: completions from older buffers are ignored.
    private var generation = 0
    private var configObserver: NSObjectProtocol?
    /// The microphone setting is on: the iOS audio session must also record.
    private let recording: Bool

    /// Sets the audio session up now, at session start, so the first packets don't wait for
    /// (and glitch on) the session and engine coming up.
    init(recording: Bool = false) {
        self.recording = recording
        queue.async { Self.activateSession(recording: recording) }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            queue.async { self.restartAfterConfigurationChange() }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    func play(_ header: AudioHeader, _ packets: [[UInt8]]) {
        queue.async { [self] in
            if header != self.header { configure(header) }
            guard let decoder, engine.isRunning else { return }
            for packet in packets {
                guard let pcm = decoder.decode(packet) else { continue }
                switch gate.offer() {
                case .drop:
                    continue
                case .schedule(let startPlayback, let fadeIn):
                    if fadeIn { Self.fadeIn(pcm) }
                    let scheduled = generation
                    node.scheduleBuffer(pcm) { [weak self] in
                        guard let self else { return }
                        queue.async { self.finished(generation: scheduled) }
                    }
                    if startPlayback { node.play() }
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            generation += 1
            node.stop()
            engine.stop()
            header = nil
            decoder = nil
            gate.reset()
        }
    }

    private func finished(generation scheduled: Int) {
        guard scheduled == generation else { return }
        // Ran dry: pause until a few packets are queued again instead of playing gaps.
        if gate.finished() { node.pause() }
    }

    /// iOS audio session. .playback plays with the mute switch on; mixWithOthers leaves other apps' audio alone.
    /// With the mic on: .playAndRecord in voice-chat mode (echo cancelling), out of the speaker, not the earpiece.
    /// 48 kHz matches the console's Opus, so iOS doesn't resample; a 10 ms IO buffer matches one packet.
    static func activateSession(recording: Bool) {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if recording {
            try? session.setCategory(
                .playAndRecord, mode: .voiceChat, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        }
        try? session.setPreferredSampleRate(48_000)
        try? session.setPreferredIOBufferDuration(0.01)
        do { try session.setActive(true) } catch { print("[psstream] audio session: \(error)") }
        #endif
    }

    private func configure(_ header: AudioHeader) {
        self.header = header
        generation += 1
        node.stop()
        gate.reset()
        decoder = OpusDecoder(header)
        guard let decoder else {
            print("[psstream] Opus decoder unavailable")
            return
        }
        if engine.attachedNodes.contains(node) == false { engine.attach(node) }
        engine.connect(node, to: engine.mainMixerNode, format: decoder.output)
        engine.prepare()
        // Again here, not only in init: after the app was in the background iOS may have deactivated the audio session,
        // and the engine won't start (or stays silent) on an inactive session.
        Self.activateSession(recording: recording)
        do { try engine.start() } catch { print("[psstream] audio engine: \(error)") }
        // The node starts once the gate has a few packets queued (see `play`).
    }

    /// The output route or format changed (headphones, Bluetooth, the mic turning on): the engine
    /// stops itself. Rebuild the connection and re-prime from the next packet.
    private func restartAfterConfigurationChange() {
        guard let decoder else { return }
        generation += 1
        node.stop()
        gate.reset()
        engine.connect(node, to: engine.mainMixerNode, format: decoder.output)
        Self.activateSession(recording: recording)
        do { try engine.start() } catch { print("[psstream] audio engine restart: \(error)") }
    }

    /// 5 ms linear ramp from silence on the buffer's first frames.
    private static func fadeIn(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let ramp = min(frames, Int(buffer.format.sampleRate / 200))
        guard ramp > 1 else { return }
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            for i in 0..<ramp { samples[i] *= Float(i) / Float(ramp) }
        }
    }
}
