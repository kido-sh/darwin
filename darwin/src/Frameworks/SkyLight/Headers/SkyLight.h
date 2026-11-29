/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room SkyLight.framework compatibility bridge (SLS/CGS -> Yozora).
 * Translates Apple window-server connection, window, surface, and display
 * geometry APIs directly onto YozoraClient + 128-bit IOSurface tokens.
 */
#pragma once
#ifndef KIDO_SKYLIGHT_H
#define KIDO_SKYLIGHT_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if __has_include(<CoreFoundation/CFCGTypes.h>)
#include <CoreFoundation/CFCGTypes.h>
#elif __has_include(<CoreGraphics/CGGeometry.h>)
#include <CoreGraphics/CGGeometry.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KSL_EXPORT __attribute__((visibility("default")))

#if !defined(CGERROR_H_) && !defined(KIDO_CGERROR_DEFINED)
#define KIDO_CGERROR_DEFINED 1
typedef int32_t CGError;
enum {
    kCGErrorSuccess           = 0,
    kCGErrorFailure           = 1000,
    kCGErrorIllegalArgument   = 1001,
    kCGErrorInvalidConnection = 1002,
    kCGErrorInvalidContext    = 1003,
    kCGErrorCannotComplete    = 1004,
    kCGErrorNotImplemented    = 1006,
    kCGErrorRangeCheck        = 1007,
    kCGErrorTypeCheck         = 1008,
    kCGErrorInvalidOperation  = 1010,
    kCGErrorNoneAvailable     = 1011,
};
#endif

#if !defined(CGDIRECTDISPLAY_H_) && !defined(KIDO_CGDIRECTDISPLAY_DEFINED)
#define KIDO_CGDIRECTDISPLAY_DEFINED 1
typedef uint32_t CGDirectDisplayID;
#endif

typedef int32_t  CGSConnectionID;
typedef int32_t  SLSConnectionID;
typedef uint32_t CGSWindowID;
typedef uint32_t SLSWindowID;
typedef uint32_t CGSSurfaceID;
typedef uint32_t SLSSurfaceID;
typedef void    *CGSRegionObj;
typedef void    *SLSRegionObj;

typedef enum CGSWindowOrderingMode {
    kCGSOrderAbove = 1,
    kCGSOrderBelow = -1,
    kCGSOrderOut   = 0,
} CGSWindowOrderingMode;

enum {
    kCGSBackingRetained    = 0,
    kCGSBackingNonRetained = 1,
    kCGSBackingBuffered    = 2,
};

/* --- Region Helpers --- */

KSL_EXPORT CGError CGSNewRegionWithRect(const CGRect *rect, CGSRegionObj *outRegion);
KSL_EXPORT CGError CGSReleaseRegion(CGSRegionObj region);
KSL_EXPORT CGError CGSGetRegionBounds(CGSRegionObj region, CGRect *outRect);

/* --- Connection Management --- */

KSL_EXPORT CGSConnectionID CGSMainConnectionID(void);
KSL_EXPORT SLSConnectionID SLSMainConnectionID(void);
KSL_EXPORT CGSConnectionID CGSDefaultConnectionForThread(void);
KSL_EXPORT SLSConnectionID SLSDefaultConnectionForThread(void);

/* --- Window Lifecycle & Geometry --- */

KSL_EXPORT CGError CGSNewWindow(CGSConnectionID cid,
                                int backingType,
                                float x,
                                float y,
                                CGSRegionObj region,
                                CGSWindowID *outWid);
KSL_EXPORT CGError SLSNewWindow(SLSConnectionID cid,
                                int backingType,
                                float x,
                                float y,
                                SLSRegionObj region,
                                SLSWindowID *outWid);

KSL_EXPORT CGError CGSReleaseWindow(CGSConnectionID cid, CGSWindowID wid);
KSL_EXPORT CGError SLSReleaseWindow(SLSConnectionID cid, SLSWindowID wid);

KSL_EXPORT CGError CGSOrderWindow(CGSConnectionID cid,
                                  CGSWindowID wid,
                                  CGSWindowOrderingMode place,
                                  CGSWindowID relativeToWindowID);
KSL_EXPORT CGError SLSOrderWindow(SLSConnectionID cid,
                                  SLSWindowID wid,
                                  CGSWindowOrderingMode place,
                                  SLSWindowID relativeToWindowID);

KSL_EXPORT CGError CGSMoveWindow(CGSConnectionID cid,
                                 CGSWindowID wid,
                                 const CGPoint *point);
KSL_EXPORT CGError SLSMoveWindow(SLSConnectionID cid,
                                 SLSWindowID wid,
                                 const CGPoint *point);

KSL_EXPORT CGError CGSSetWindowShape(CGSConnectionID cid,
                                     CGSWindowID wid,
                                     float xOffset,
                                     float yOffset,
                                     CGSRegionObj shape);
KSL_EXPORT CGError SLSSetWindowShape(SLSConnectionID cid,
                                     SLSWindowID wid,
                                     float xOffset,
                                     float yOffset,
                                     SLSRegionObj shape);

KSL_EXPORT CGError CGSSetWindowTitle(CGSConnectionID cid,
                                     CGSWindowID wid,
                                     CFStringRef title);
KSL_EXPORT CGError SLSSetWindowTitle(SLSConnectionID cid,
                                     SLSWindowID wid,
                                     CFStringRef title);

KSL_EXPORT CGError CGSGetWindowBounds(CGSConnectionID cid,
                                      CGSWindowID wid,
                                      CGRect *outBounds);
KSL_EXPORT CGError SLSGetWindowBounds(SLSConnectionID cid,
                                      SLSWindowID wid,
                                      CGRect *outBounds);

/* --- Surface Binding & Flushing (128-bit IOSurface Token -> Yozora) --- */

KSL_EXPORT CGError CGSAddSurface(CGSConnectionID cid,
                                 CGSWindowID wid,
                                 CGSSurfaceID *outSid);
KSL_EXPORT CGError SLSAddSurface(SLSConnectionID cid,
                                 SLSWindowID wid,
                                 SLSSurfaceID *outSid);

KSL_EXPORT CGError CGSRemoveSurface(CGSConnectionID cid,
                                    CGSWindowID wid,
                                    CGSSurfaceID sid);
KSL_EXPORT CGError SLSRemoveSurface(SLSConnectionID cid,
                                    SLSWindowID wid,
                                    SLSSurfaceID sid);

KSL_EXPORT CGError CGSBindSurface(CGSConnectionID cid,
                                  CGSWindowID wid,
                                  CGSSurfaceID sid,
                                  uint32_t width,
                                  uint32_t height,
                                  uint32_t pixelFormat,
                                  uint32_t bytesPerRow,
                                  uint32_t scale120,
                                  const uint8_t token[16]);
KSL_EXPORT CGError SLSBindSurface(SLSConnectionID cid,
                                  SLSWindowID wid,
                                  SLSSurfaceID sid,
                                  uint32_t width,
                                  uint32_t height,
                                  uint32_t pixelFormat,
                                  uint32_t bytesPerRow,
                                  uint32_t scale120,
                                  const uint8_t token[16]);

KSL_EXPORT CGError CGSFlushSurface(CGSConnectionID cid,
                                   CGSWindowID wid,
                                   CGSSurfaceID sid,
                                   const CGRect *damageRect);
KSL_EXPORT CGError SLSFlushSurface(SLSConnectionID cid,
                                   SLSWindowID wid,
                                   SLSSurfaceID sid,
                                   const CGRect *damageRect);

/* --- Display Geometry --- */

KSL_EXPORT CGDirectDisplayID CGMainDisplayID(void);
KSL_EXPORT CGRect CGDisplayBounds(CGDirectDisplayID display);
KSL_EXPORT size_t CGDisplayPixelsWide(CGDirectDisplayID display);
KSL_EXPORT size_t CGDisplayPixelsHigh(CGDirectDisplayID display);
KSL_EXPORT double CGDisplayBackingScaleFactor(CGDirectDisplayID display);

/* --- Kido Internal Bridge Helpers (Used by AppKit / Tests) --- */

KSL_EXPORT CGError KidoSkyLightBindSurfaceWithSync(CGSConnectionID cid,
                                                   CGSWindowID wid,
                                                   CGSSurfaceID sid,
                                                   uint32_t width,
                                                   uint32_t height,
                                                   uint32_t pixelFormat,
                                                   uint32_t bytesPerRow,
                                                   uint32_t scale120,
                                                   const uint8_t token[16],
                                                   uint64_t acquireEventID,
                                                   uint64_t acquireValue);
KSL_EXPORT CGError KidoSkyLightSetWindowStyle(CGSConnectionID cid,
                                              CGSWindowID wid,
                                              uint32_t styleMask,
                                              uint32_t role);
KSL_EXPORT CGError KidoSkyLightSetWindowFlags(CGSConnectionID cid,
                                              CGSWindowID wid,
                                              uint32_t winFlags);
KSL_EXPORT CGError CGSSetWindowLevel(CGSConnectionID cid, CGSWindowID wid, int32_t level);
KSL_EXPORT CGError SLSSetWindowLevel(SLSConnectionID cid, SLSWindowID wid, int32_t level);
KSL_EXPORT CGError CGSSetWindowBackgroundBlurRadius(CGSConnectionID cid, CGSWindowID wid, int32_t radius);
KSL_EXPORT CGError SLSSetWindowBackgroundBlurRadius(SLSConnectionID cid, SLSWindowID wid, int32_t radius);
KSL_EXPORT void KidoSkyLightSetCurrentModifierFlags(uint64_t flags);
KSL_EXPORT uint64_t KidoSkyLightGetCurrentModifierFlags(void);
KSL_EXPORT int32_t KidoSkyLightGetWindowBlurRadius(CGSConnectionID cid, CGSWindowID wid);
KSL_EXPORT uint32_t KidoSkyLightGetYozoraWindowID(CGSConnectionID cid, CGSWindowID wid);
KSL_EXPORT uint32_t KidoSkyLightGetYozoraSurfaceID(CGSConnectionID cid,
                                                   CGSWindowID wid,
                                                   CGSSurfaceID sid);
KSL_EXPORT CGSWindowID KidoSkyLightWindowForYozoraID(CGSConnectionID cid, uint32_t yzWinID);
KSL_EXPORT bool KidoSkyLightConnectToPath(CGSConnectionID cid, const char *socketPath);
KSL_EXPORT void KidoSkyLightSetAppID(const char *appID);
KSL_EXPORT uint32_t KidoSkyLightGetScale120(CGSConnectionID cid);
KSL_EXPORT uint64_t KidoSkyLightGetConnectionGeneration(CGSConnectionID cid);
KSL_EXPORT void KidoSkyLightResetForTesting(void);

#ifdef __OBJC__
@class YozoraClient;
KSL_EXPORT YozoraClient *KidoSkyLightGetYozoraClient(CGSConnectionID cid);
#endif

#ifdef __cplusplus
}
#endif
#endif /* KIDO_SKYLIGHT_H */
