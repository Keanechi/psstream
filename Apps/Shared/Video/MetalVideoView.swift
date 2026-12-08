import SwiftUI
import QuartzCore
import Synchronization
import RemotePlayKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Hosts a CAMetalLayer and a render loop that shows the newest decoded frame each refresh
/// (ADR 0005). The layer follows the view's size, so fold/unfold, Stage Manager and Mac window
/// resizes only change the drawable size; the session and decoder keep running.
struct MetalVideoView {
    let feed: VideoFeed
    let renderer: MetalVideoRenderer
    let scaling: ScalingMode
    let upscaling: AutoSwitch
    let highFrameRate: AutoSwitch
}

/// Draws the video from a CAMetalDisplayLink on its own render thread (CLAUDE.md, Moonlight-style). The link
/// hands over a ready drawable each refresh, so nothing waits for `nextDrawable` and nothing about the
/// picture depends on the main thread being free. The main actor only passes settings and size changes in.
final class RenderLoop: NSObject, CAMetalDisplayLinkDelegate, Sendable {
    private struct Shared {
        var scaling: ScalingMode = .fit
        var upscaling: AutoSwitch = .auto
        var highFrameRate: AutoSwitch = .auto
        var displayMaxHz = 60
        var needsRedraw = true
        var stopped = false
        /// The view is out of its window: don't draw, so this loop can't take frames from the shared
        /// renderer's slot that a visible view should show.
        var paused = false
        /// What the current frame rate range was made from; rebuilt when any of it changes.
        var rateKey: RateKey?
    }

    private struct RateKey: Equatable {
        let lowPower: Bool
        let setting: AutoSwitch
        let displayMaxHz: Int
    }

    private let shared = Mutex(Shared())
    private let renderer: MetalVideoRenderer
    /// Only touched on the render thread after init (CAMetalLayer is built for off-main drawing); the main
    /// thread sets `drawableSize` in layout, which CAMetalLayer allows.
    nonisolated(unsafe) private let layer: CAMetalLayer

    init(layer: CAMetalLayer, renderer: MetalVideoRenderer) {
        self.layer = layer
        self.renderer = renderer
        super.init()
        let thread = Thread { [self] in runThread() }
        thread.name = "com.keanechi.psstream.render"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Ends the render thread within 100 ms. The thread holds the loop until then.
    func stop() { shared.withLock { $0.stopped = true } }

    /// Off-window: stop drawing at once (the link itself pauses within 100 ms). Back: redraw the last frame.
    func setPaused(_ paused: Bool) {
        shared.withLock { s in
            s.paused = paused
            if !paused { s.needsRedraw = true }
        }
    }

    func update(scaling: ScalingMode, upscaling: AutoSwitch, highFrameRate: AutoSwitch) {
        shared.withLock { s in
            if s.scaling != scaling || s.upscaling != upscaling { s.needsRedraw = true }
            s.scaling = scaling
            s.upscaling = upscaling
            s.highFrameRate = highFrameRate
        }
    }

    /// The layer changed size (fold/unfold, window resize) or screen: draw the last frame again.
    func layerChanged(displayMaxHz: Int) {
        LatencyProbe.shared.setDisplay(maxHz: displayMaxHz)
        shared.withLock { s in
            s.needsRedraw = true
            s.displayMaxHz = displayMaxHz
        }
    }

    private func runThread() {
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        // Lowest latency: the drawable is handed over one frame ahead of its display time, not two.
        link.preferredFrameLatency = 1
        let runLoop = RunLoop.current
        // Keeps run(mode:before:) from returning at once (and spinning) while the link has nothing scheduled.
        runLoop.add(Port(), forMode: .default)
        link.add(to: runLoop, forMode: .default)
        // ponytail: polls the stop and pause flags every 100 ms; a run-loop source to wake it at once if teardown speed ever matters.
        while true {
            let (stopped, paused) = shared.withLock { ($0.stopped, $0.paused) }
            if stopped { break }
            if link.isPaused != paused { link.isPaused = paused }
            _ = runLoop.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
        }
        link.invalidate()
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        LatencyProbe.shared.tick(at: update.targetPresentationTimestamp)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let (settings, newKey) = shared.withLock { s -> (Shared, RateKey?) in
            let snapshot = s
            guard !s.paused else { return (snapshot, nil) }
            s.needsRedraw = false
            let key = RateKey(lowPower: lowPower, setting: s.highFrameRate, displayMaxHz: s.displayMaxHz)
            guard key != s.rateKey else { return (snapshot, nil) }
            s.rateKey = key
            return (snapshot, key)
        }
        guard !settings.paused else { return }
        if let key = newKey {
            let r = RenderMath.frameRateRange(key.setting, lowPowerMode: key.lowPower, displayMaxHz: key.displayMaxHz)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: r.min, maximum: r.max, preferred: r.preferred)
        }
        let again = renderer.draw(
            into: update.drawable, layer: layer, scaling: settings.scaling, upscaling: settings.upscaling,
            redraw: settings.needsRedraw)
        if again { shared.withLock { $0.needsRedraw = true } }
    }
}

#if os(iOS)
extension MetalVideoView: UIViewRepresentable {
    final class LayerView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
        var loop: RenderLoop?

        override func layoutSubviews() {
            super.layoutSubviews()
            let scale = window?.screen.scale ?? traitCollection.displayScale
            metalLayer.contentsScale = scale
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            if metalLayer.drawableSize != size {
                metalLayer.drawableSize = size
                loop?.layerChanged(displayMaxHz: maxHz)
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            loop?.setPaused(window == nil)
            loop?.layerChanged(displayMaxHz: maxHz)
        }

        private var maxHz: Int { window?.screen.maximumFramesPerSecond ?? 60 }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        renderer.configure(view.metalLayer)
        renderer.reset()
        view.loop = RenderLoop(layer: view.metalLayer, renderer: renderer)
        update(view.loop)
        feed.attach(metal: renderer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) { update(view.loop) }

    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        view.loop?.stop()
        view.loop = nil
    }
}
#else
extension MetalVideoView: NSViewRepresentable {
    final class LayerView: NSView {
        let metalLayer = CAMetalLayer()
        var loop: RenderLoop?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func makeBackingLayer() -> CALayer { metalLayer }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            noteFullScreen()
            let scale = window?.backingScaleFactor ?? 2
            metalLayer.contentsScale = scale
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            if metalLayer.drawableSize != size {
                metalLayer.drawableSize = size
                loop?.layerChanged(displayMaxHz: maxHz)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            loop?.setPaused(window == nil)
            loop?.layerChanged(displayMaxHz: maxHz)
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(noteFullScreen), name: name, object: window)
            }
        }

        /// For the latency log: a windowed app goes through the compositor, which can add a frame.
        @objc private func noteFullScreen() {
            LatencyProbe.shared.setFullScreen(window.map { $0.styleMask.contains(.fullScreen) })
        }

        private var maxHz: Int { window?.screen?.maximumFramesPerSecond ?? 60 }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        renderer.configure(view.metalLayer)
        view.metalLayer.backgroundColor = CGColor.black
        renderer.reset()
        view.loop = RenderLoop(layer: view.metalLayer, renderer: renderer)
        update(view.loop)
        feed.attach(metal: renderer)
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) { update(view.loop) }

    static func dismantleNSView(_ view: LayerView, coordinator: ()) {
        view.loop?.stop()
        view.loop = nil
    }
}
#endif

extension MetalVideoView {
    @MainActor fileprivate func update(_ loop: RenderLoop?) {
        loop?.update(scaling: scaling, upscaling: upscaling, highFrameRate: highFrameRate)
    }
}

/// The stream picture: Metal when the setting is on and the device has it, otherwise the
/// AVSampleBufferDisplayLayer fallback.
struct VideoSurface: View {
    let feed: VideoFeed
    let scaling: ScalingMode
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.settings.metalRenderer, let renderer = MetalVideoRenderer.shared {
            MetalVideoView(
                feed: feed, renderer: renderer, scaling: scaling,
                upscaling: model.settings.upscaling, highFrameRate: model.settings.highFrameRate)
        } else {
            VideoLayerView(feed: feed, scaling: scaling)
        }
    }
}
