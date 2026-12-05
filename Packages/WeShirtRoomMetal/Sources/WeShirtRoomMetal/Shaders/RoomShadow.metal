#include <metal_stdlib>
#include "RoomCommon.h"
using namespace metal;

vertex float4 room_shadow_vertex(
    const device RoomVertex* vertices [[buffer(0)]],
    constant RoomFrameUniforms& frame [[buffer(1)]],
    constant RoomDrawUniforms& draw [[buffer(2)]],
    uint vid [[vertex_id]]
) {
    float4 worldPos = draw.modelMatrix * float4(float3(vertices[vid].position), 1.0);
    return frame.lightViewProjection * worldPos;
}
