import Foundation
import Observation
import AVFoundation
import QuartzCore
import RemotePlayKit

/// The stream's video source as the views see it: real stats while frames flow, or `failed`
/// if VideoToolbox can't run here (then the view falls back to the drawn test pattern).
///
/// Today the frames come from `LoopbackWorker`, which encodes a test pattern and decodes it
/// through the same path console video will take. M4 swaps the worker's source for the network.
@MainActor
@Observable
final class VideoFeed {
    private(set) var stats: StreamStats?
    private(set) var failed = false
    private(set) var summary = "Test video · 720p · 60 · H.264"

    private let worker = LoopbackWorker()

    /// Set while the Metal renderer shows the video, for its render time and present drops.
    @ObservationIgnored private var metal: MetalVideoRenderer?

    func attach(_ renderer: AVSampleBufferVideoRenderer) {
        metal = nil
        worker.attach(renderer)
    }

    /// The feed that last attached to the shared Metal renderer. Only it may reset the renderer on stop,
    /// so an older feed going away can't blank a newer stream's picture.
    private weak static var metalOwner: VideoFeed?

    func attach(metal renderer: MetalVideoRenderer) {
        metal = renderer
        Self.metalOwner = self
        worker.attach(metal: renderer)
    }

    /// Adds what only the Metal renderer knows to the pipeline's numbers.
    private func publish(_ stats: StreamStats) {
        var stats = stats
        if let metal {
            stats.renderMs = metal.renderMs
            stats.droppedAtPresent = metal.slot.droppedAtPresent
        }
        self.stats = stats
    }

    func start() {
        worker.start(
            onStats: { [weak self] stats in
                Task { @MainActor in self?.publish(stats) }
            },
            onFailure: { [weak self] in
                Task { @MainActor in self?.failed = true }
            }
        )
    }

    /// Real session: frames arrive from the console through `relay` and are decoded as they come.
    func startNetwork(relay: FrameRelay, codec: VideoCodec) {
        summary = "Console video · \(codec == .hevc ? "HEVC" : "H.264")"
        worker.startNetwork(
            codec: codec,
            rtt: { relay.rttMs },
            onStats: { [weak self] stats in Task { @MainActor in self?.publish(stats) } },
            onFailure: { [weak self] in Task { @MainActor in self?.failed = true } },
            needKeyframe: { [weak relay] in relay?.needKeyframe() }
        )
        relay.target = { [worker] frame, arrived, assembled in worker.push(frame, arrived: arrived, assembled: assembled) }
        // Frames that came before this view was ready were dropped, possibly the first keyframe: ask for one.
        relay.needKeyframe()
    }

    /// Reconnecting: stop feeding frames so the last one stays on screen (UX_SPEC §3.6).
    func setPaused(_ paused: Bool) { worker.setPaused(paused) }

    func stop() {
        worker.stop()
        // Let go of the last picture (a decoder pool buffer) once the stream is gone.
        if Self.metalOwner === self { metal?.reset() }
    }
}

/// Runs encode → decode → enqueue on one serial queue at 60 Hz, off the main thread.
/// @unchecked Sendable: every mutable property is only touched on `queue`.
final class LoopbackWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.keanechi.psstream.video", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var encoder: TestPatternEncoder?
    private var decoder = H264Decoder()
    private var accumulator = VideoStatsAccumulator()
    private var renderer: AVSampleBufferVideoRenderer?
    /// The Metal renderer takes decoded frames instead of `renderer` when attached (ADR 0005).
    private var metal: MetalVideoRenderer?
    private var paused = false
    private var errors = 0
    private var lastStatsAt: Double = 0
    private var onStats: (@Sendable (StreamStats) -> Void)?
    private var onFailure: (@Sendable () -> Void)?
    private var rtt: (@Sendable () -> Double)?
    /// Network mode: asks the console for a keyframe when decoding can't continue.
    private var needKeyframe: (@Sendable () -> Void)?
    private var network = false
    private var frameNumber: Int64 = 0
    private var lastHDR = false

    func attach(_ renderer: AVSampleBufferVideoRenderer) {
        nonisolated(unsafe) let renderer = renderer
        queue.async {
            self.renderer = renderer
            self.metal = nil
        }
    }

    func attach(metal: MetalVideoRenderer) {
        queue.async {
            self.metal = metal
            self.renderer = nil
        }
    }

    /// Hands a decoded frame to whichever display is attached. False if it had to be dropped.
    private func show(_ frame: DecodedFrame) throws -> Bool {
        if let metal {
            // Newest-wins at the next display refresh; late frames are counted there.
            metal.submit(frame)
            return true
        }
        guard let renderer else { return false }
        if renderer.status == .failed { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else { return false }
        renderer.enqueue(try H264Decoder.displaySampleBuffer(for: frame))
        return true
    }

    func start(onStats: @escaping @Sendable (StreamStats) -> Void, onFailure: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard timer == nil else { return }
            self.onStats = onStats
            self.onFailure = onFailure
            do {
                encoder = try TestPatternEncoder(width: 1280, height: 720, fps: 60)
            } catch {
                onFailure()
                return
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 60), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func startNetwork(
        codec: VideoCodec, rtt: @escaping @Sendable () -> Double, onStats: @escaping @Sendable (StreamStats) -> Void,
        onFailure: @escaping @Sendable () -> Void, needKeyframe: @escaping @Sendable () -> Void
    ) {
        queue.async { [self] in
            network = true
            self.needKeyframe = needKeyframe
            decoder = H264Decoder(codec: codec)
            self.rtt = rtt
            self.onStats = onStats
            self.onFailure = onFailure
        }
    }

    /// One Annex B frame from the console: decode now, show it, drop it if the display is behind.
    func push(_ frame: [UInt8], arrived: Double, assembled: Double) {
        queue.async { [self] in
            // Decode even before a display is attached, so the decoder keeps its parameter sets and references.
            guard network, !paused else { return }
            let now = ProcessInfo.processInfo.systemUptime
            frameNumber += 1
            do {
                if var decoded = try decoder.decode(annexB: Data(frame), presentationTime: CMTime(value: frameNumber, timescale: 60)) {
                    let decodedAt = ProcessInfo.processInfo.systemUptime
                    decoded.arrivedToDecodedMs = (decodedAt - arrived) * 1000
                    decoded.decodedHostTime = CACurrentMediaTime()
                    LatencyProbe.shared.record(.assembly, ms: (assembled - arrived) * 1000)
                    LatencyProbe.shared.record(.decode, ms: (decodedAt - assembled) * 1000)
                    lastHDR = decoded.isHDR
                    if try show(decoded) {
                        let shown = ProcessInfo.processInfo.systemUptime
                        accumulator.recordFrame(bytes: frame.count, decodeMs: decoded.decodeMs, at: now,
                                                latencyMs: (shown - arrived) * 1000, assemblyMs: (assembled - arrived) * 1000)
                    } else {
                        accumulator.recordDrop(at: now)
                    }
                }
            } catch {
                // A frame that won't decode (no parameter sets yet, or a lost reference): drop it and ask for a keyframe.
                accumulator.recordDrop(at: now)
                needKeyframe?()
                if frameNumber < 5 { print("[psstream] decode error \(error)") }
            }
            if now - lastStatsAt >= 0.5 {
                lastStatsAt = now
                var snapshot = accumulator.snapshot(at: now, rttMs: rtt?() ?? 0)
                snapshot.hdr = lastHDR
                onStats?(snapshot)
                if frameNumber % 120 < 30 {
                    print(String(format: "[psstream] latency %.1f ms (assembly %.1f, decode %.1f), rtt %.1f, %.1f Mb/s, dropped %d",
                                 snapshot.frameLatencyMs, snapshot.assemblyMs, snapshot.decodeMs, snapshot.rttMs, snapshot.bitrateMbps, snapshot.droppedFrames))
                }
            }
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async { self.paused = paused }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            encoder = nil
            network = false
            renderer?.flush()
        }
    }

    private func tick() {
        guard !paused, let encoder, renderer != nil || metal != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        do {
            let unit = try encoder.nextAccessUnit()
            if let frame = try decoder.decode(annexB: unit.data, presentationTime: unit.pts) {
                if try show(frame) {
                    accumulator.recordFrame(bytes: unit.data.count, decodeMs: frame.decodeMs, at: now)
                } else {
                    // Late: drop it rather than queue (CLAUDE.md streaming principles).
                    accumulator.recordDrop(at: now)
                }
            }
            errors = 0
        } catch {
            errors += 1
            accumulator.recordDrop(at: now)
            if errors >= 10 {
                timer?.cancel()
                timer = nil
                onFailure?()
                return
            }
        }
        // 2 Hz, matching the overlay (UX_SPEC §3.6). Loopback has no network, so RTT is 0.
        if now - lastStatsAt >= 0.5 {
            lastStatsAt = now
            onStats?(accumulator.snapshot(at: now, rttMs: 0))
        }
    }
}
