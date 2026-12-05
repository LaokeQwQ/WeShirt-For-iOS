#include <metal_stdlib>
#include "RoomPBRHelpers.h"
using namespace metal;

fragment float4 room_lights_fragment(RoomVertexOut in [[stage_in]]) {
    return float4(in.color.rgb, 1.0);
}
