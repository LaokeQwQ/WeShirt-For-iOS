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

static inline float tileCellHash(float2 cell) {
    return fract(sin(dot(cell, float2(127.1, 311.7))) * 43758.5453123);
}

fragment float4 room_surfaces_fragment(
    RoomVertexOut in [[stage_in]],
    constant RoomFrameUniforms& frame [[buffer(0)]],
    constant RoomDrawUniforms& draw [[buffer(1)]],
    depth2d<float> shadowMap [[texture(0)]],
    sampler shadowSampler [[sampler(0)]]
) {
    float3 baseColor = in.color.rgb;
    float roughness = draw.roughness;
    float metallic = draw.metallic;

    // Analytic anti-aliased architectural ceramic tiles on matte room floor & perimeter walls.
    if (metallic < 0.05 && roughness > 0.70) {
        float3 N = normalize(in.worldNormal);
        float3 P = in.worldPosition;

        // Upward-facing room floor slab (0.50 m x 0.50 m porcelain tiles, flush 3.5 mm grout).
        if (N.y > 0.90 && P.y > -0.015 && P.y < 0.015 && abs(P.x) <= 2.10 && P.z >= -2.40 && P.z <= 5.20) {
            float2 tileCoord = P.xz / 0.50;
            float2 cell = floor(tileCoord);
            float2 f = fract(tileCoord);
            float2 distToEdge = min(f, 1.0 - f);
            float2 fw = max(fwidth(tileCoord), float2(0.0005));

            // Crisp 5 mm architectural grout across a 500 mm tile => half-width = 0.0052 in tile UV units.
            constexpr float halfGrout = 0.0052;
            float2 aa = smoothstep(halfGrout - fw, halfGrout + fw, distToEdge);
            float tileMask = aa.x * aa.y;
            float distanceFade = 1.0 - smoothstep(0.22, 0.62, max(fw.x, fw.y));
            float groutAmount = (1.0 - tileMask) * distanceFade;

            float tileVar = 1.0 + (tileCellHash(cell) - 0.5) * 0.032;
            float3 tileColor = baseColor * tileVar;
            float3 groutColor = float3(0.663, 0.635, 0.576); // #A9A293 crisp warm-stone grout

            // Subtle baked perimeter ambient occlusion along left/right & rear walls so machines/walls feel grounded.
            float wallHalfW = draw.padding0 > 0.5 ? draw.padding0 : 2.05;
            float rearZ = draw.padding1 < -0.5 ? draw.padding1 : -2.10;
            float edgeX = smoothstep(0.0, 0.34, wallHalfW - abs(P.x));
            float edgeZ = smoothstep(0.0, 0.30, P.z - rearZ);
            float floorAO = mix(0.88, 1.0, edgeX * edgeZ);

            baseColor = mix(tileColor, groutColor, groutAmount) * floorAO;
            roughness = mix(0.68, 0.94, groutAmount);
        } else {
            bool isGuiyuanSideWall = abs(N.x) > 0.90 && abs(P.x) > 2.02 && P.y >= 0.0 && P.y <= 2.62;
            bool isLiuyuanSideWall = abs(N.x) > 0.90 && abs(P.x) > 1.70 && abs(P.x) < 1.74 && P.y >= 0.0 && P.y <= 2.58;
            bool isRearWall = N.z > 0.90 && P.z < -2.04 && P.y >= 0.0 && P.y <= 2.62;

            if (isGuiyuanSideWall || isLiuyuanSideWall || isRearWall) {
                float2 wallCoord = isRearWall ? float2(P.x, P.y) / 0.30 : float2(P.z, P.y) / 0.30;
                float2 cell = floor(wallCoord);
                float2 f = fract(wallCoord);
                float2 distToEdge = min(f, 1.0 - f);
                float2 fw = max(fwidth(wallCoord), float2(0.0005));

                // Clean 3 mm grout across a 300 mm wall tile => half-width = 0.0052.
                constexpr float halfWallGrout = 0.0052;
                float2 aa = smoothstep(halfWallGrout - fw, halfWallGrout + fw, distToEdge);
                float tileMask = aa.x * aa.y;
                float distanceFade = 1.0 - smoothstep(0.22, 0.62, max(fw.x, fw.y));
                float groutAmount = (1.0 - tileMask) * distanceFade;

                float tileVar = 1.0 + (tileCellHash(cell) - 0.5) * 0.020;
                float3 tileColor = baseColor * tileVar;
                float3 groutColor = float3(0.745, 0.722, 0.671); // #BEB8AB clean wall grout

                // Subtle baseboard & ceiling-corner contact AO.
                float baseAO = mix(0.91, 1.0, smoothstep(0.0, 0.24, P.y));
                float topAO = mix(0.94, 1.0, smoothstep(0.0, 0.22, 2.60 - P.y));
                baseColor = mix(tileColor, groutColor, groutAmount) * baseAO * topAO;
                roughness = mix(0.68, 0.92, groutAmount);
            }
        }
    }

    return evaluateRoomPBR(in, baseColor, roughness, metallic, frame, shadowMap, shadowSampler);
}
