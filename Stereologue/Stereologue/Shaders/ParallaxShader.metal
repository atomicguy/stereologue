//
//  ParallaxShader.metal
//  Stereologue
//
//  Synthesizes a viewpoint between (or slightly beyond) the two eyes of a
//  stereo pair by warping each eye along its disparity map and blending.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

constexpr sampler linearClamp(address::clamp_to_edge, filter::linear);

/// Decodes a disparity channel (0…1) to a fraction of image width.
static float decode(half channel, float maxMagnitude) {
    return (float(channel) - 0.5) * 2.0 * maxMagnitude;
}

/// Backward-warps one eye to viewpoint offset `shift` (in eye-baselines).
/// The disparity is re-evaluated at the first estimate's source point — one
/// fixed-point step — which sharpens depth edges for almost no cost.
static half4 warped(texture2d<half> eye, texture2d<half> disparity,
                    int channel, float2 uv, float shift, float maxMagnitude) {
    float d = decode(disparity.sample(linearClamp, uv)[channel], maxMagnitude);
    float2 source = float2(uv.x - shift * d, uv.y);
    d = decode(disparity.sample(linearClamp, source)[channel], maxMagnitude);
    source = float2(uv.x - shift * d, uv.y);
    return eye.sample(linearClamp, source);
}

/// `viewpoint`: 0 = left eye, 1 = right eye; values outside 0…1 extrapolate.
/// Red channel of `disparity` is left→right, green is right→left
/// (see `DisparityMap`).
[[ stitchable ]] half4 parallaxView(float2 position, half4 color,
                                    texture2d<half> left,
                                    texture2d<half> right,
                                    texture2d<half> disparity,
                                    float2 size,
                                    float viewpoint,
                                    float maxMagnitude) {
    float2 uv = position / size;
    half4 fromLeft = warped(left, disparity, 0, uv, viewpoint, maxMagnitude);
    half4 fromRight = warped(right, disparity, 1, uv, 1.0 - viewpoint, maxMagnitude);
    return mix(fromLeft, fromRight, half(saturate(viewpoint)));
}
