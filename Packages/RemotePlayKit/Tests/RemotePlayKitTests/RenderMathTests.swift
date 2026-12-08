import Foundation
import Testing
@testable import RemotePlayKit

@Suite("Metal video path decisions")
struct RenderMathTests {
    let video = CGSize(width: 1920, height: 1080)

    @Test func fitLetterboxesZoomCropsFillStretches() {
        // 4:3 drawable: fit keeps full width, shrinks height; zoom keeps full height, overflows width.
        let drawable = CGSize(width: 1600, height: 1200)
        let fit = RenderMath.quadScale(video: video, drawable: drawable, mode: .fit)
        #expect(fit.width == 1 && abs(fit.height - 0.75) < 0.0001)
        let zoom = RenderMath.quadScale(video: video, drawable: drawable, mode: .zoom)
        #expect(abs(zoom.width - 1.3333) < 0.001 && zoom.height == 1)
        #expect(RenderMath.quadScale(video: video, drawable: drawable, mode: .fill) == CGSize(width: 1, height: 1))
        #expect(RenderMath.presentedSize(video: video, drawable: drawable, mode: .fit) == CGSize(width: 1600, height: 900))
    }

    @Test func duoInnerScreenAspect() {
        // ~1.4:1 inner screen (CLAUDE.md device notes): fit leaves bars top and bottom.
        let fit = RenderMath.quadScale(video: video, drawable: CGSize(width: 2800, height: 2000), mode: .fit)
        #expect(fit.width == 1 && fit.height < 1)
    }

    @Test func degenerateSizesDoNotDivideByZero() {
        #expect(RenderMath.quadScale(video: .zero, drawable: CGSize(width: 10, height: 10), mode: .fit) == CGSize(width: 1, height: 1))
        #expect(RenderMath.quadScale(video: video, drawable: .zero, mode: .zoom) == CGSize(width: 1, height: 1))
    }

    @Test func upscaleOnlyWhenBiggerAndSupported() {
        let big = CGSize(width: 2560, height: 1440)
        #expect(RenderMath.shouldUpscale(.auto, video: video, presented: big, supported: true))
        #expect(!RenderMath.shouldUpscale(.auto, video: video, presented: big, supported: false))
        #expect(!RenderMath.shouldUpscale(.auto, video: video, presented: CGSize(width: 1950, height: 1097), supported: true))
        #expect(!RenderMath.shouldUpscale(.off, video: video, presented: big, supported: true))
        #expect(RenderMath.shouldUpscale(.on, video: video, presented: video, supported: true))
        // Never "upscale" to a smaller output (MetalFX spatial needs output ≥ input).
        #expect(!RenderMath.shouldUpscale(.on, video: video, presented: CGSize(width: 1280, height: 720), supported: true))
    }

    @Test func frameRateRange() {
        #expect(RenderMath.frameRateRange(.auto, lowPowerMode: false, displayMaxHz: 120).preferred == 120)
        #expect(RenderMath.frameRateRange(.auto, lowPowerMode: true, displayMaxHz: 120).preferred == 60)
        #expect(RenderMath.frameRateRange(.on, lowPowerMode: true, displayMaxHz: 120).preferred == 120)
        #expect(RenderMath.frameRateRange(.on, lowPowerMode: false, displayMaxHz: 60).max == 60)
        #expect(RenderMath.frameRateRange(.off, lowPowerMode: false, displayMaxHz: 120).max == 60)
    }

    @Test func yuvVideoRangeMapsToRGB() {
        for bt709 in [false, true] {
            let c = RenderMath.YUVConversion.videoRange(bt709: bt709)
            let black = c.rgb(y: 16 / 255, cb: 128 / 255, cr: 128 / 255)
            let white = c.rgb(y: 235 / 255, cb: 128 / 255, cr: 128 / 255)
            #expect(abs(black.0) < 1e-4 && abs(black.1) < 1e-4 && abs(black.2) < 1e-4)
            #expect(abs(white.0 - 1) < 1e-4 && abs(white.1 - 1) < 1e-4 && abs(white.2 - 1) < 1e-4)
        }
        // BT.709 pure red: Y 63, Cb 102, Cr 240 (8-bit video range).
        let red = RenderMath.YUVConversion.videoRange(bt709: true).rgb(y: 63 / 255, cb: 102 / 255, cr: 240 / 255)
        #expect(red.0 > 0.97 && red.1 < 0.03 && red.2 < 0.03)
    }

    @Test func latestSlotKeepsNewestAndCountsDrops() {
        let slot = LatestFrameSlot<Int>()
        #expect(slot.take() == nil)
        slot.put(1)
        slot.put(2)
        slot.put(3)
        #expect(slot.take() == 3)
        #expect(slot.take() == nil)
        #expect(slot.droppedAtPresent == 2)
        slot.put(4)
        #expect(slot.take() == 4)
        #expect(slot.droppedAtPresent == 2)
    }
}
