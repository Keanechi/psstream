# 0005: Metal video path

Date: 2026-12-07. Status: proposed (Keane to confirm after a live test).

## Context

Video has been decoded by VideoToolbox and shown with `AVSampleBufferDisplayLayer` (marked display-immediately).
That is simple and works, but it gives no control over *when* a frame reaches the screen, no way to drop a
stale frame in favour of a newer one at refresh time, no 120 Hz pacing control, and no upscaling when a
1080p stream fills a larger window (iPad, Mac, Duo inner screen). CLAUDE.md asks to pace frames to the
display link and keep the jitter buffer minimal.

## Decision

Show video with Metal by default, keep `AVSampleBufferDisplayLayer` as a fallback behind the
"Metal renderer" setting.

- VideoToolbox outputs IOSurface-backed, Metal-compatible `CVPixelBuffer`s (4:2:0 biplanar, 8-bit;
  10-bit maps to 16-bit unorm planes when HDR lands). `CVMetalTextureCache` wraps the planes, no copy.
- A display link (CADisplayLink on iOS, the NSView display link on macOS) shows the **newest** decoded
  frame each refresh; a frame replaced before it was shown counts as "late" in the stats overlay.
- Frame rate range up to 120 Hz where the screen allows it ("120 Hz frame pacing": Auto = off in Low
  Power Mode). iOS needs `CADisableMinimumFrameDurationOnPhone`.
- YUV → RGB in a fragment shader (BT.601 by default as the launch spec asks; BT.709 when the stream's
  VUI says so). Fit, Fill and Zoom match the old layer gravities (`RenderMath.quadScale`).
- MetalFX spatial upscaling when the picture is shown at least 10 % bigger than it's streamed
  ("MetalFX upscaling": Auto). Not available in the simulator; falls back to bilinear sampling.
- Shaders are compiled from source at first use, so building needs no separate Metal toolchain.
- The layer follows its view's size, so fold/unfold and window resizes change only the drawable size and
  redraw the last frame; the session never restarts. RemotePlayKit stays UIKit/AppKit-free (the pure
  decisions are in `RenderMath`; drawing lives in `Apps/Shared/Video`).

## Consequences

- More code to own than a system layer, and GPU work per refresh (measured as "Render" in the overlay).
- If Metal misbehaves on some device, turning the setting off restores the old path with no restart of the app.
- "Latency" in the overlay still ends at hand-off to the renderer, not at the actual present.
