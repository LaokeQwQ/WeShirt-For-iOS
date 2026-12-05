#ifndef WESHIRT_ROOM_PBR_HELPERS_H
#define WESHIRT_ROOM_PBR_HELPERS_H

#include <metal_stdlib>
#include "RoomCommon.h"
using namespace metal;

struct RoomVertexOut {
    float4 position [[position]];
    float3 worldPosition;
    float3 worldNormal;
    float4 shadowPosition;
    float4 color;
    float2 uv;
};

static inline float3 srgbToLinear(float3 c) {
    return pow(max(c, float3(0.0)), float3(2.2));
}

static inline float3 linearToSrgb(float3 c) {
    return pow(max(c, float3(0.0)), float3(1.0 / 2.2));
}

static inline float3 acesToneMap(float3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), float3(0.0), float3(1.0));
}

static inline float samplePCFShadow(
    float4 shadowPosition,
    depth2d<float> shadowMap,
    sampler shadowSampler,
    float bias
) {
    float3 ndc = shadowPosition.xyz / max(shadowPosition.w, 1e-5);
    float2 uv = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0 || ndc.z < 0.0 || ndc.z > 1.0) {
        return 1.0;
    }
    float2 texel = 1.0 / float2(float(shadowMap.get_width()), float(shadowMap.get_height()));
    float currentDepth = ndc.z - bias;
    float sum = 0.0;
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            sum += shadowMap.sample_compare(shadowSampler, uv + float2(dx, dy) * texel, currentDepth);
        }
    }
    return sum / 9.0;
}

static inline float4 evaluateRoomPBR(
    RoomVertexOut in,
    float3 srgbBaseColor,
    float roughness,
    float metallic,
    constant RoomFrameUniforms& frame,
    depth2d<float> shadowMap,
    sampler shadowSampler
) {
    float3 albedo = srgbToLinear(srgbBaseColor);
    float3 N = normalize(in.worldNormal);
    float3 V = normalize(frame.cameraPosition - in.worldPosition);
    float3 L = normalize(-frame.lightDirection);
    float3 H = normalize(V + L);

    float NdotL = max(dot(N, L), 0.0);
    float NdotV = max(dot(N, V), 0.001);
    float NdotH = max(dot(N, H), 0.0);
    float VdotH = max(dot(V, H), 0.0);

    float r = clamp(roughness, 0.08, 1.0);
    float a = r * r;
    float a2 = a * a;

    // GGX normal distribution
    float denom = (NdotH * NdotH) * (a2 - 1.0) + 1.0;
    float D = a2 / max(M_PI_F * denom * denom, 1e-5);

    // Schlick-GGX geometry
    float k = (r + 1.0) * (r + 1.0) / 8.0;
    float Gv = NdotV / (NdotV * (1.0 - k) + k);
    float Gl = NdotL / (NdotL * (1.0 - k) + k);
    float G = Gv * Gl;

    // Schlick Fresnel
    float3 F0 = mix(float3(0.04), albedo, metallic);
    float3 F = F0 + (1.0 - F0) * pow(1.0 - VdotH, 5.0);

    float3 specular = (D * G * F) / max(4.0 * NdotV * NdotL, 1e-4);
    float3 kD = (1.0 - F) * (1.0 - metallic);
    float3 diffuse = kD * albedo / M_PI_F;

    float shadow = samplePCFShadow(in.shadowPosition, shadowMap, shadowSampler, frame.shadowBias);
    // Soft realistic indoor shadows matching Android v0.1.12 architectural room daylight.
    float3 direct = (diffuse + specular) * frame.lightColor * NdotL * mix(0.56, 1.0, shadow);

    // 1-band warm-neutral SH irradiance matching bright tiled laundry room ambient bounce.
    float hemi = clamp(N.y * 0.5 + 0.5, 0.0, 1.0);
    float3 shTint = mix(float3(0.76, 0.78, 0.82), float3(0.96, 0.97, 0.99), hemi);
    float3 indirectDiffuse = (1.0 - metallic * 0.75) * albedo * shTint * frame.ambientStrength;
    float3 indirectSpec = F0 * shTint * (1.0 - r * 0.65) * (frame.ambientStrength * 0.42);

    float3 color = (direct + indirectDiffuse + indirectSpec) * frame.exposure;
    color = acesToneMap(color);
    return float4(linearToSrgb(color), 1.0);
}

#endif
