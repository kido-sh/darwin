/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible QuartzCore overlay
 * (CAFrameRateRange, CATransform3D, CACurrentMediaTime, CALayer bridging).
 */

@_exported import QuartzCore

extension CAFrameRateRange: Equatable {
  public init(minimum: Float, maximum: Float, preferred: Float? = nil) {
    self = CAFrameRateRangeMake(minimum, maximum, preferred ?? 0.0)
  }

  public static func == (lhs: CAFrameRateRange, rhs: CAFrameRateRange) -> Bool {
    return CAFrameRateRangeIsEqualToRange(lhs, rhs)
  }
}

extension CATransform3D: Equatable {
  public static var identity: CATransform3D {
    return CATransform3DIdentity
  }

  public var isIdentity: Bool {
    return CATransform3DIsIdentity(self)
  }

  public static func == (lhs: CATransform3D, rhs: CATransform3D) -> Bool {
    return CATransform3DEqualToTransform(lhs, rhs)
  }
}
