#ifndef WESHIRT_ROOM_COMMON_H
#define WESHIRT_ROOM_COMMON_H

#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;
typedef packed_float3 room_packed_float3;
typedef packed_float4 room_packed_float4;
typedef packed_float2 room_packed_float2;
typedef float4x4 room_float4x4;
typedef float3 room_float3;
#else
#include <simd/simd.h>
typedef struct {
    float x;
    float y;
    float z;
} room_packed_float3;
typedef struct {
    float x;
    float y;
    float z;
    float w;
} room_packed_float4;
typedef struct {
    float x;
    float y;
} room_packed_float2;
typedef simd_float4x4 room_float4x4;
typedef simd_float3 room_float3;
#endif

typedef struct {
    room_packed_float3 position; // offset 0,  12 bytes
    room_packed_float3 normal;   // offset 12, 12 bytes
    room_packed_float4 color;    // offset 24, 16 bytes
    room_packed_float2 uv;       // offset 40,  8 bytes
} RoomVertex;                    // total 48 bytes

typedef struct {
    room_float4x4 viewProjection;
    room_float4x4 lightViewProjection;
    room_float3 cameraPosition;
    float exposure;
    room_float3 lightDirection;
    float shadowBias;
    room_float3 lightColor;
    float ambientStrength;
} RoomFrameUniforms;

typedef struct {
    room_float4x4 modelMatrix;
    room_float4x4 normalMatrix;
    float roughness;
    float metallic;
    float padding0;
    float padding1;
} RoomDrawUniforms;

#ifndef __METAL_VERSION__
static inline RoomVertex roomVertexMake(
    float px, float py, float pz,
    float nx, float ny, float nz,
    float r, float g, float b, float a,
    float u, float v
) {
    RoomVertex out;
    out.position = (room_packed_float3){ px, py, pz };
    out.normal = (room_packed_float3){ nx, ny, nz };
    out.color = (room_packed_float4){ r, g, b, a };
    out.uv = (room_packed_float2){ u, v };
    return out;
}
#endif

#endif
