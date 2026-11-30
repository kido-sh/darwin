/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible ObjectiveC overlay
 * (Selector, ObjCBool, autoreleasepool, NSObject Equatable/Hashable).
 */

@_exported import ObjectiveC

@frozen
public struct ObjCBool: ExpressibleByBooleanLiteral, CustomStringConvertible {
  @usableFromInline
  internal var _value: Bool

  @inlinable
  public init(_ value: Bool) {
    self._value = value
  }

  @inlinable
  public init(booleanLiteral value: Bool) {
    self._value = value
  }

  @inlinable
  public var boolValue: Bool {
    return _value
  }

  public var description: String {
    return _value ? "true" : "false"
  }
}

@_semantics("convertToObjectiveC")
@_transparent
public func _convertBoolToObjCBool(_ x: Bool) -> ObjCBool {
  return ObjCBool(x)
}

@_semantics("convertFromObjectiveC")
@_transparent
public func _convertObjCBoolToBool(_ x: ObjCBool) -> Bool {
  return x.boolValue
}

@frozen
public struct Selector: ExpressibleByStringLiteral, Equatable, Hashable, CustomStringConvertible {
  @usableFromInline
  internal var ptr: OpaquePointer

  public init(_ str: String) {
    self.ptr = str.withCString { cstr in
      return OpaquePointer(sel_registerName(cstr))
    }
  }

  public init(stringLiteral value: String) {
    self.init(value)
  }

  public var description: String {
    return String(cString: sel_getName(UnsafeRawPointer(ptr)))
  }

  public static func == (lhs: Selector, rhs: Selector) -> Bool {
    return sel_isEqual(UnsafeRawPointer(lhs.ptr), UnsafeRawPointer(rhs.ptr))
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(UnsafeRawPointer(ptr))
  }
}

public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
  let pool = objc_autoreleasePoolPush()
  defer { objc_autoreleasePoolPop(pool) }
  return try body()
}

extension NSObject: Equatable, Hashable {
  public static func == (lhs: NSObject, rhs: NSObject) -> Bool {
    return lhs.isEqual(rhs)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(self.hash)
  }

  public func _rawHashValue(seed: Int) -> Int {
    /* Deterministic seeded splitmix64 mixing of (seed, self.hash). */
    var x = UInt64(bitPattern: Int64(seed)) ^ (UInt64(self.hash) &+ 0x9e3779b97f4a7c15)
    x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
    x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
    x ^= (x >> 31)
    return Int(bitPattern: UInt(truncatingIfNeeded: x))
  }
}
