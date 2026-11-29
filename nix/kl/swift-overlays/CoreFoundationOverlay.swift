/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible CoreFoundation overlay (_CFObject).
 */

@_silgen_name("kido_cf_equal")
private func _kidoCFEqual(_ a: UnsafeRawPointer, _ b: UnsafeRawPointer) -> Bool

@_silgen_name("kido_cf_hash")
private func _kidoCFHash(_ a: UnsafeRawPointer) -> UInt

public protocol _CFObject: AnyObject, Hashable {}

extension _CFObject {
  public static func == (lhs: Self, rhs: Self) -> Bool {
    let pa = Unmanaged.passUnretained(lhs).toOpaque()
    let pb = Unmanaged.passUnretained(rhs).toOpaque()
    return _kidoCFEqual(pa, pb)
  }

  public var hashValue: Int {
    let p = Unmanaged.passUnretained(self).toOpaque()
    return Int(bitPattern: _kidoCFHash(p))
  }

  public func hash(into hasher: inout Hasher) {
    let p = Unmanaged.passUnretained(self).toOpaque()
    hasher.combine(_kidoCFHash(p))
  }
}

@inline(never)
public func _kidoSwiftCoreFoundationVersion() -> Int32 {
  return 1
}
