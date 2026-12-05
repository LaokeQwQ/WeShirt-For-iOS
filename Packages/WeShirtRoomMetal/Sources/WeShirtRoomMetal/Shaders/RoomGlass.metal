#include <metal_stdlib>
#include "RoomPBRHelpers.h"
using namespace metal;

fragment float4 room_glass_fragment(RoomVertexOut in [[stage_in]]) {
    constexpr float alpha = 0.07;
    return float4(in.color.rgb * alpha, alpha);
}
