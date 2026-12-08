import SwiftUI
import AVFoundation
import RemotePlayKit

/// Hosts an AVSampleBufferDisplayLayer as the view's own layer, so it resizes with the window
/// (fold/unfold, Stage Manager, Mac resize) without restarting anything.
struct VideoLayerView {
    let feed: VideoFeed
    let scaling: ScalingMode

    static func gravity(_ scaling: ScalingMode) -> AVLayerVideoGravity {
        switch scaling {
        case .fit: .resizeAspect
        case .fill: .resize
        case .zoom: .resizeAspectFill
        }
    }
}

#if os(iOS)
extension VideoLayerView: UIViewRepresentable {
    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.displayLayer.videoGravity = Self.gravity(scaling)
        feed.attach(view.displayLayer.sampleBufferRenderer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.displayLayer.videoGravity = Self.gravity(scaling)
    }
}
#else
extension VideoLayerView: NSViewRepresentable {
    final class LayerView: NSView {
        let displayLayer = AVSampleBufferDisplayLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func makeBackingLayer() -> CALayer { displayLayer }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.displayLayer.backgroundColor = CGColor.black
        view.displayLayer.videoGravity = Self.gravity(scaling)
        feed.attach(view.displayLayer.sampleBufferRenderer)
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {
        view.displayLayer.videoGravity = Self.gravity(scaling)
    }
}
#endif
