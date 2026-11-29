/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible AppKit overlay
 * (/usr/lib/swift/libswiftAppKit.dylib).
 */

@_exported import AppKit
import CoreGraphics
import Foundation
import ObjectiveC
@_implementationOnly import KidoAppKitHelpers

public func NSApplicationMain(
  _ argc: Int32,
  _ argv: UnsafeMutablePointer<UnsafeMutablePointer<Int8>?>
) -> Int32 {
  return kido_ak_application_main(argc, argv)
}

extension NSEdgeInsets: Equatable {
  public static func == (lhs: NSEdgeInsets, rhs: NSEdgeInsets) -> Bool {
    return lhs.top == rhs.top &&
      lhs.left == rhs.left &&
      lhs.bottom == rhs.bottom &&
      lhs.right == rhs.right
  }
}

public let NSEdgeInsetsZero = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
