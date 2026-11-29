/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Minato v0 native Metal multi-window compositor renderer on CAMetalLayer,
 * zero-copy 128-bit IOSurface textures, and KMTL_OP_POLL_INPUT raw input ring.
 */
#pragma once

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import "MinatoState.h"

@interface MinatoRenderer : NSObject
@property (nonatomic, readonly) id<MTLDevice> device;
@property (nonatomic, readonly) CAMetalLayer *metalLayer;
@property (nonatomic, readonly) BOOL headlessMode;
@property (nonatomic, readonly) uint32_t physWidth;
@property (nonatomic, readonly) uint32_t physHeight;

- (instancetype)initWithWidth:(uint32_t)physW
                       height:(uint32_t)physH
                        vsync:(BOOL)vsync
                     headless:(BOOL)headless
                        error:(NSError **)errorOut;

/* Poll VirtioMetal raw input ring (opcode 83) and feed events into compositor. */
- (NSUInteger)pollInputIntoCompositor:(MinatoCompositor *)compositor;

/* Composite all visible windows in z-order onto CAMetalLayer (or headless target). */
- (BOOL)renderFrameWithCompositor:(MinatoCompositor *)compositor
                  outPresentNsOut:(uint64_t *)outPresentNs;

/* Evict cached SHM/IOSurface entries associated with a destroyed window. */
- (void)invalidateSurfaceForWindow:(MinatoWindow *)window;

/* Wait for last submitted GPU command buffer. */
- (void)waitIdle;

/* Read back headless target pixels and dump a valid RGBA PNG (for headless verification). */
- (BOOL)dumpHeadlessPNGToPath:(NSString *)path
              verifyNonBlank:(BOOL *)outNonBlank
                   outAvgRGB:(double [3])outAvgRGB;
@end
