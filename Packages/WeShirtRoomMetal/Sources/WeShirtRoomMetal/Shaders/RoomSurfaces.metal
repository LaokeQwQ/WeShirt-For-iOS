#include <metal_stdlib>
#include "RoomPBRHelpers.h"
using namespace metal;

vertex RoomVertexOut room_main_vertex(
    const device RoomVertex* vertices [[buffer(0)]],
    constant RoomFrameUniforms& frame [[buffer(1)]],
    constant RoomDrawUniforms& draw [[buffer(2)]],
    uint vid [[vertex_id]]
) {
    RoomVertex v = vertices[vid];
    float4 worldPos = draw.modelMatrix * float4(float3(v.position), 1.0);
    float3 worldNormal = normalize((draw.normalMatrix * float4(float3(v.normal), 0.0)).xyz);

    RoomVertexOut out;
    out.position = frame.viewProjection * worldPos;
    out.worldPosition = worldPos.xyz;
    out.worldNormal = worldNormal;
    out.shadowPosition = frame.lightViewProjection * worldPos;
    out.color = float4(v.color);
    out.uv = float2(v.uv);
    return out;
}

fragment float4 room_surfaces_fragment(
    RoomVertexOut in [[stage_in]],
    constant RoomFrameUniforms& frame [[buffer(0)]],
    constant RoomDrawUniforms& draw [[buffer(1)]],
    depth2d<float> shadowMap [[texture(0)]],
    sampler shadowSampler [[sampler(0)]]
) {
    return evaluateRoomPBR(in, in.color.rgb, draw.roughness, draw.metallic, frame, shadowMap, shadowSampler);
}
