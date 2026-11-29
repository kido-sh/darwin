/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once
#ifndef CG_EXTERN
#ifdef __cplusplus
#define CG_EXTERN extern "C" __attribute__((visibility("default")))
#else
#define CG_EXTERN extern __attribute__((visibility("default")))
#endif
#endif
#ifndef CG_INLINE
#define CG_INLINE static inline
#endif
#ifndef CG_AVAILABLE_STARTING
#define CG_AVAILABLE_STARTING(...)
#endif
#ifndef CG_AVAILABLE_BUT_DEPRECATED
#define CG_AVAILABLE_BUT_DEPRECATED(...)
#endif
#ifndef __CG_DEPRECATED_ENUMERATOR
#define __CG_DEPRECATED_ENUMERATOR
#endif
#include "CoreGraphics.h"
