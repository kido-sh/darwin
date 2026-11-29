/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5 ABI-compatible @frozen 16-byte Foundation.Data layout.
 * On 64-bit Darwin, Data._Representation occupies 16 bytes with top-2-bit tag
 * in the second word (x1 >> 62):
 *   0: inline (up to 14 bytes + 1 length byte, no heap refs)
 *   1: slice  (Range<Int32> in x0 + __DataStorage ref in x1 & 0x3fffffffffffffff)
 *   2: large  (_RangeReference ref in x0 + __DataStorage ref in x1 & 0x3fffffffffffffff)
 *   3: empty  (w0 = 0, w1 = 0xc000000000000000, no heap refs)
 */

@_exported import Foundation

@usableFromInline
internal final class __DataStorage {
  @usableFromInline
  internal var _bytes: UnsafeMutableRawPointer?
  @usableFromInline
  internal var _length: Int
  @usableFromInline
  internal var _capacity: Int
  @usableFromInline
  internal var _offset: Int

  internal init(bytes: UnsafeRawPointer?, length: Int) {
    let clamped = max(0, length)
    self._length = clamped
    self._capacity = clamped
    self._offset = 0
    if clamped > 0 {
      let ptr = UnsafeMutableRawPointer.allocate(byteCount: clamped, alignment: 8)
      if let src = bytes {
        ptr.copyMemory(from: src, byteCount: clamped)
      } else {
        ptr.initializeMemory(as: UInt8.self, repeating: 0, count: clamped)
      }
      self._bytes = ptr
    } else {
      self._bytes = nil
    }
  }

  deinit {
    _bytes?.deallocate()
  }
}

@usableFromInline
internal final class _RangeReference {
  internal var range: Range<Int>

  internal init(_ range: Range<Int>) {
    self.range = range
  }
}

@frozen
public struct Data {
  @usableFromInline
  @frozen
  internal struct InlineData {
    @usableFromInline
    internal typealias Buffer = (
      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    @usableFromInline
    internal var bytes: Buffer

    @usableFromInline
    internal var length: UInt8

    internal static let maxCapacity = 14

    internal init() {
      self.bytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
      self.length = 0
    }

    internal init(bytes src: UnsafeRawPointer, count: Int) {
      self.bytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
      self.length = UInt8(count)
      withUnsafeMutableBytes(of: &self.bytes) { dst in
        if count > 0, let base = dst.baseAddress {
          base.copyMemory(from: src, byteCount: count)
        }
      }
    }

    internal var count: Int {
      return Int(length)
    }

    internal func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
      var copy = self.bytes
      let n = Int(self.length)
      return try Swift.withUnsafeBytes(of: &copy) { raw in
        return try body(UnsafeRawBufferPointer(start: raw.baseAddress, count: n))
      }
    }
  }

  @usableFromInline
  @frozen
  internal struct InlineSlice {
    @usableFromInline
    internal var slice: Range<Int32>

    @usableFromInline
    internal var storage: __DataStorage

    internal init(slice: Range<Int32>, storage: __DataStorage) {
      self.slice = slice
      self.storage = storage
    }

    internal var count: Int {
      return Int(slice.upperBound) - Int(slice.lowerBound)
    }

    internal var lowerBound: Int {
      return Int(slice.lowerBound)
    }
  }

  @usableFromInline
  @frozen
  internal struct LargeSlice {
    @usableFromInline
    internal var slice: _RangeReference

    @usableFromInline
    internal var storage: __DataStorage

    internal init(slice: _RangeReference, storage: __DataStorage) {
      self.slice = slice
      self.storage = storage
    }

    internal var count: Int {
      return slice.range.count
    }

    internal var lowerBound: Int {
      return slice.range.lowerBound
    }
  }

  @usableFromInline
  @frozen
  internal enum _Representation {
    case empty
    case inline(InlineData)
    case slice(InlineSlice)
    case large(LargeSlice)
  }

  @usableFromInline
  internal var _representation: _Representation

  public init() {
    self._representation = .empty
  }

  public init(bytes: UnsafeRawPointer, count: Int) {
    if count <= 0 {
      self._representation = .empty
    } else if count <= InlineData.maxCapacity {
      self._representation = .inline(InlineData(bytes: bytes, count: count))
    } else if count <= Int(Int32.max) {
      let storage = __DataStorage(bytes: bytes, length: count)
      self._representation = .slice(InlineSlice(slice: 0..<Int32(count), storage: storage))
    } else {
      let storage = __DataStorage(bytes: bytes, length: count)
      let rangeRef = _RangeReference(0..<count)
      self._representation = .large(LargeSlice(slice: rangeRef, storage: storage))
    }
  }

  public init(count: Int) {
    if count <= 0 {
      self._representation = .empty
    } else if count <= InlineData.maxCapacity {
      var inline = InlineData()
      inline.length = UInt8(count)
      self._representation = .inline(inline)
    } else if count <= Int(Int32.max) {
      let storage = __DataStorage(bytes: nil, length: count)
      self._representation = .slice(InlineSlice(slice: 0..<Int32(count), storage: storage))
    } else {
      let storage = __DataStorage(bytes: nil, length: count)
      let rangeRef = _RangeReference(0..<count)
      self._representation = .large(LargeSlice(slice: rangeRef, storage: storage))
    }
  }

  public var count: Int {
    switch _representation {
    case .empty:
      return 0
    case .inline(let inline):
      return inline.count
    case .slice(let slice):
      return slice.count
    case .large(let large):
      return large.count
    }
  }

  public var isEmpty: Bool {
    return count == 0
  }

  public func withUnsafeBytes<ResultType>(
    _ body: (UnsafeRawBufferPointer) throws -> ResultType
  ) rethrows -> ResultType {
    switch _representation {
    case .empty:
      return try body(UnsafeRawBufferPointer(start: nil, count: 0))
    case .inline(let inline):
      return try inline.withUnsafeBytes(body)
    case .slice(let slice):
      return try withExtendedLifetime(slice.storage) {
        let start = slice.storage._bytes?.advanced(by: slice.lowerBound)
        return try body(UnsafeRawBufferPointer(start: start, count: slice.count))
      }
    case .large(let large):
      return try withExtendedLifetime(large.storage) {
        let start = large.storage._bytes?.advanced(by: large.lowerBound)
        return try body(UnsafeRawBufferPointer(start: start, count: large.count))
      }
    }
  }
}

extension Data: Equatable {
  public static func == (lhs: Data, rhs: Data) -> Bool {
    if lhs.count != rhs.count {
      return false
    }
    if lhs.count == 0 {
      return true
    }
    return lhs.withUnsafeBytes { lb in
      rhs.withUnsafeBytes { rb in
        guard lb.baseAddress != nil, rb.baseAddress != nil else {
          return lb.count == rb.count
        }
        return lb.elementsEqual(rb)
      }
    }
  }
}

extension Data: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(count)
    withUnsafeBytes { buf in
      hasher.combine(bytes: buf)
    }
  }
}

extension Data: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSData

  public func _bridgeToObjectiveC() -> NSData {
    switch _representation {
    case .empty:
      return NSData()
    case .inline(let inline):
      return inline.withUnsafeBytes { buf in
        return NSData(bytes: buf.baseAddress, length: buf.count)
      }
    case .slice(let slice):
      return withExtendedLifetime(slice.storage) {
        let start = slice.storage._bytes?.advanced(by: slice.lowerBound)
        return NSData(bytes: start, length: slice.count)
      }
    case .large(let large):
      return withExtendedLifetime(large.storage) {
        let start = large.storage._bytes?.advanced(by: large.lowerBound)
        return NSData(bytes: start, length: large.count)
      }
    }
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSData, result: inout Data?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSData,
    result: inout Data?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSData?) -> Data {
    guard let ns = source else {
      return Data()
    }
    let len = Int(ns.length)
    if len <= 0 {
      return Data()
    }
    return withExtendedLifetime(ns) {
      guard let ptr = ns.bytes else {
        return Data(count: len)
      }
      return Data(bytes: ptr, count: len)
    }
  }
}
