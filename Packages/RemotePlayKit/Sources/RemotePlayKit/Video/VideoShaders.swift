import Foundation

/// Metal shader source for the app's video renderer. Plain text so RemotePlayKit stays free of
/// UI frameworks and the build needs no Metal toolchain; the app compiles it at first use.
public enum VideoShaders {
    /// docs/decisions/0005-metal-video-path.md. Kept in sync with RenderMath.YUVConversion;
    /// RenderMathTests compiles and runs it.
    public static let source = """
        // Video shaders for the Metal renderer (docs/decisions/0005-metal-video-path.md).
        #include <metal_stdlib>
        using namespace metal;

        struct VideoVertexOut {
            float4 position [[position]];
            float2 uv;
        };

        // Full-screen triangle strip scaled by `scale` (half-extent in NDC): fit, fill or zoom.
        vertex VideoVertexOut videoVertex(uint vid [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
            const float2 positions[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
            const float2 uvs[4] = { float2(0, 1), float2(1, 1), float2(0, 0), float2(1, 0) };
            VideoVertexOut out;
            out.position = float4(positions[vid] * scale, 0, 1);
            out.uv = uvs[vid];
            return out;
        }

        // Matches RenderMath.YUVConversion: rgb = matrix * ((yuv - offset) * rangeScale).
        struct YUVUniforms {
            float3x3 matrix;
            float3 offset;
            float3 rangeScale;
        };

        // 4:2:0 biplanar: luma plane (r8Unorm, or r16Unorm for 10-bit) and interleaved chroma (rg8/rg16Unorm).
        fragment float4 yuvFragment(VideoVertexOut in [[stage_in]],
                                    texture2d<float> luma [[texture(0)]],
                                    texture2d<float> chroma [[texture(1)]],
                                    constant YUVUniforms &u [[buffer(0)]]) {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            float3 yuv = float3(luma.sample(s, in.uv).r, chroma.sample(s, in.uv).rg);
            float3 rgb = u.matrix * ((yuv - u.offset) * u.rangeScale);
            return float4(saturate(rgb), 1);
        }

        // Second pass after MetalFX: draw the upscaled RGB picture.
        fragment float4 rgbFragment(VideoVertexOut in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            return float4(picture.sample(s, in.uv).rgb, 1);
        }
        """
}
