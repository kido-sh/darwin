/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room QuartzCore CABase header for KidoDarwin darwin-sdk.
 */

#ifndef _KIDO_QUARTZCORE_CABASE_H_
#define _KIDO_QUARTZCORE_CABASE_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>

#if !defined(CGFLOAT_DEFINED)
#if defined(__LP64__) && __LP64__
typedef double CGFloat;
#else
typedef float CGFloat;
#endif
#define CGFLOAT_DEFINED 1
#endif

#ifdef __cplusplus
#define CA_EXTERN extern "C"
#else
#define CA_EXTERN extern
#endif

CA_EXTERN CFTimeInterval CACurrentMediaTime(void);

#endif /* _KIDO_QUARTZCORE_CABASE_H_ */
