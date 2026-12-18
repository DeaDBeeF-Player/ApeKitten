/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_SIMD_SIMD_H
#define APEKITTEN_SIMD_SIMD_H

#include <stdint.h>

typedef float vector_float2 __attribute__((ext_vector_type(2)));
typedef float vector_float3 __attribute__((ext_vector_type(3)));
typedef float vector_float4 __attribute__((ext_vector_type(4)));

typedef uint32_t vector_uint2 __attribute__((ext_vector_type(2)));
typedef uint32_t vector_uint3 __attribute__((ext_vector_type(3)));
typedef uint32_t vector_uint4 __attribute__((ext_vector_type(4)));

typedef int32_t vector_int2 __attribute__((ext_vector_type(2)));
typedef int32_t vector_int3 __attribute__((ext_vector_type(3)));
typedef int32_t vector_int4 __attribute__((ext_vector_type(4)));

typedef vector_float2 simd_float2;
typedef vector_float3 simd_float3;
typedef vector_float4 simd_float4;
typedef vector_uint2 simd_uint2;
typedef vector_uint3 simd_uint3;
typedef vector_uint4 simd_uint4;
typedef vector_int2 simd_int2;
typedef vector_int3 simd_int3;
typedef vector_int4 simd_int4;

static inline simd_float2 simd_make_float2(float x, float y) {
    return (simd_float2){ x, y };
}

static inline simd_float3 simd_make_float3(float x, float y, float z) {
    return (simd_float3){ x, y, z };
}

static inline simd_float4 simd_make_float4(float x, float y, float z, float w) {
    return (simd_float4){ x, y, z, w };
}

static inline simd_uint2 simd_make_uint2(uint32_t x, uint32_t y) {
    return (simd_uint2){ x, y };
}

static inline simd_int2 simd_make_int2(int32_t x, int32_t y) {
    return (simd_int2){ x, y };
}

#endif /* APEKITTEN_SIMD_SIMD_H */
