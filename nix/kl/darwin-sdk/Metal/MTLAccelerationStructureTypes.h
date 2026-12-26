/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room Metal acceleration structure math and sizing types matching
 * Apple's macOS Metal.framework ABI.
 */
#ifndef _KIDO_MTL_ACCELERATION_STRUCTURE_TYPES_H_
#define _KIDO_MTL_ACCELERATION_STRUCTURE_TYPES_H_

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct _MTLPackedFloat3 {
    union {
        struct {
            float x;
            float y;
            float z;
        };
        float elements[3];
    };
} MTLPackedFloat3;

static inline MTLPackedFloat3 MTLPackedFloat3Make(float x, float y, float z) {
    MTLPackedFloat3 v;
    v.x = x;
    v.y = y;
    v.z = z;
    return v;
}

typedef struct _MTLPackedFloat4x3 {
    MTLPackedFloat3 columns[4];
} MTLPackedFloat4x3;

typedef struct {
    unsigned long accelerationStructureSize;
    unsigned long buildScratchBufferSize;
    unsigned long refitScratchBufferSize;
} MTLAccelerationStructureSizes;

#ifdef __cplusplus
}
#endif

#endif /* _KIDO_MTL_ACCELERATION_STRUCTURE_TYPES_H_ */
