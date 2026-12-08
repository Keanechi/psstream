import Foundation

/// Platform-free decisions for the Metal video path (ADR 0005). The app's renderer does the drawing.
public enum RenderMath {
    /// Half-extent of the video quad in normalised device coordinates (1, 1 = the whole drawable).
    /// Fit letterboxes, Zoom crops (values over 1), Fill stretches. Same meaning as the
    /// AVSampleBufferDisplayLayer gravities the fallback path uses.
    public static func quadScale(video: CGSize, drawable: CGSize, mode: ScalingMode) -> CGSize {
        guard video.width > 0, video.height > 0, drawable.width > 0, drawable.height > 0 else { return CGSize(width: 1, height: 1) }
        let sx = drawable.width / video.width, sy = drawable.height / video.height
        let s: CGFloat
        switch mode {
        case .fill: return CGSize(width: 1, height: 1)
        case .fit: s = min(sx, sy)
        case .zoom: s = max(sx, sy)
        }
        return CGSize(width: video.width * s / drawable.width, height: video.height * s / drawable.height)
    }

    /// The video's on-screen size in drawable pixels (may exceed the drawable in Zoom).
    public static func presentedSize(video: CGSize, drawable: CGSize, mode: ScalingMode) -> CGSize {
        let q = quadScale(video: video, drawable: drawable, mode: mode)
        return CGSize(width: (q.width * drawable.width).rounded(), height: (q.height * drawable.height).rounded())
    }

    /// MetalFX spatial upscaling: Auto only when the picture is shown noticeably larger than it was
    /// streamed (≥ 10 % on either axis), and never when the device can't do it.
    public static func shouldUpscale(_ setting: AutoSwitch, video: CGSize, presented: CGSize, supported: Bool) -> Bool {
        guard supported, video.width > 0, video.height > 0 else { return false }
        let larger = presented.width >= video.width * 1.1 || presented.height >= video.height * 1.1
        return setting.resolve(automatic: larger) && presented.width >= video.width && presented.height >= video.height
    }

    /// Display-link rate range (min, max, preferred) in Hz. 120 Hz pacing halves the wait for the
    /// next refresh on ProMotion screens. Auto turns it off in Low Power Mode.
    public static func frameRateRange(_ setting: AutoSwitch, lowPowerMode: Bool, displayMaxHz: Int) -> (min: Float, max: Float, preferred: Float) {
        let high = setting.resolve(automatic: !lowPowerMode) && displayMaxHz >= 120
        return high ? (60, 120, 120) : (30, 60, 60)
    }

    /// BT.601 or BT.709, video range, as a 3×3 matrix (column-major, as Metal reads float3x3) plus
    /// offsets. 8-bit and 10-bit share these normalised values (the 10-bit offsets differ by < 0.1 %).
    public struct YUVConversion: Sendable, Equatable {
        public var matrix: [Float]
        public var offset: [Float]
        public var rangeScale: [Float]

        public static func videoRange(bt709: Bool) -> YUVConversion {
            // Kr/Kb: ITU-R BT.601 (0.299/0.114) and BT.709 (0.2126/0.0722).
            bt709 ? videoRange(kr: 0.2126, kb: 0.0722) : videoRange(kr: 0.299, kb: 0.114)
        }

        /// HDR: ITU-R BT.2020 non-constant luminance (Kr 0.2627, Kb 0.0593), S-017/S-019 2.2. The output stays
        /// PQ-coded; the HDR layer's ITU-R 2100 PQ colour space applies the transfer function.
        public static let bt2020 = videoRange(kr: 0.2627, kb: 0.0593)

        static func videoRange(kr: Float, kb: Float) -> YUVConversion {
            let kg = 1 - kr - kb
            // R = Y + 2(1-Kr) Cr; G = Y - 2Kb(1-Kb)/Kg Cb - 2Kr(1-Kr)/Kg Cr; B = Y + 2(1-Kb) Cb
            let matrix: [Float] = [
                1, 1, 1,
                0, -2 * kb * (1 - kb) / kg, 2 * (1 - kb),
                2 * (1 - kr), -2 * kr * (1 - kr) / kg, 0,
            ]
            // Video range: Y 16...235, Cb/Cr 16...240 (of 255).
            return YUVConversion(matrix: matrix, offset: [16 / 255, 128 / 255, 128 / 255], rangeScale: [255 / 219, 255 / 224, 255 / 224])
        }

        /// The bytes the shader's `YUVUniforms` reads: float3x3 then two float3, each column padded to 16 bytes.
        public var shaderUniforms: [Float] {
            let m = matrix
            return [m[0], m[1], m[2], 0, m[3], m[4], m[5], 0, m[6], m[7], m[8], 0] + offset + [0] + rangeScale + [0]
        }

        /// Applies the conversion on the CPU (tests, and a reference for the shader).
        public func rgb(y: Float, cb: Float, cr: Float) -> (Float, Float, Float) {
            let yy = (y - offset[0]) * rangeScale[0], u = (cb - offset[1]) * rangeScale[1], v = (cr - offset[2]) * rangeScale[2]
            let m = matrix
            return (m[0] * yy + m[3] * u + m[6] * v, m[1] * yy + m[4] * u + m[7] * v, m[2] * yy + m[5] * u + m[8] * v)
        }
    }
}

/// Newest-wins hand-off from the decode queue to the display link: a frame that is replaced before
/// it was shown counts as dropped at present. Thread-safe.
public final class LatestFrameSlot<Frame: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var frame: Frame?
    private var _droppedAtPresent = 0

    public init() {}

    public func put(_ new: Frame) {
        lock.withLock {
            if frame != nil { _droppedAtPresent += 1 }
            frame = new
        }
    }

    /// The newest frame not shown yet, or nil (then the last one stays on screen).
    public func take() -> Frame? {
        lock.withLock {
            let taken = frame
            frame = nil
            return taken
        }
    }

    public var droppedAtPresent: Int { lock.withLock { _droppedAtPresent } }

    /// A new stream: empty, count from zero.
    public func reset() {
        lock.withLock {
            frame = nil
            _droppedAtPresent = 0
        }
    }
}
