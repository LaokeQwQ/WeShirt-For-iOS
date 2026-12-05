#include <metal_stdlib>
#include "RoomPBRHelpers.h"
using namespace metal;

fragment float4 room_drum_fragment(
    RoomVertexOut in [[stage_in]],
    constant RoomFrameUniforms& frame [[buffer(0)]],
    depth2d<float> shadowMap [[texture(0)]],
    sampler shadowSampler [[sampler(0)]]
) {
    float2 uv = in.uv;
    float brush = 0.025 * sin(uv.y * 15.0) + 0.021 * sin(uv.y * 39.0);
    float2 staggered = uv;
    staggered.x += fmod(floor(uv.y), 2.0) * 0.5;
    float distanceFromCenter = length(fract(staggered) - 0.5);
    // Fade perforations smaller than one pixel to their area-weighted tone to prevent moire.
    float pixel = max(length(fwidth(uv)), 0.012);
    float hole = 1.0 - smoothstep(0.16 - min(pixel, 0.10), 0.16 + min(pixel, 0.10), distanceFromCenter);
    float shoulder = 1.0 - smoothstep(0.22, 0.28, distanceFromCenter);
    float resolve = 1.0 - smoothstep(0.25, 0.92, pixel);
    float surface = mix(0.94, 1.0 + brush + 0.12 * shoulder - 0.66 * hole, resolve);
    float3 baseColor = in.color.rgb * surface;
    float roughness = 0.52 + 0.14 * hole * resolve;
    float metallic = 0.52;
    return evaluateRoomPBR(in, baseColor, roughness, metallic, frame, shadowMap, shadowSampler);
}
