/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Synthetic ABI verification test for our clean-room @frozen 16-byte
 * Foundation.Data._Representation layout (x1 >> 62 tag handling):
 *   tag 0: inline (1..14 bytes, length in byte 14, 0 refs)
 *   tag 1: slice  (Range<Int32> in w0, (1 << 62) | storagePtr in w1)
 *   tag 2: large  (rangeRef in w0, (2 << 62) | storagePtr in w1)
 *   tag 3: empty  (w0 = 0, w1 = 0xc000000000000000, 0 refs)
 */

@usableFromInline
internal final class __TestDataStorage {
  internal static var liveCount: Int = 0
  internal var _bytes: UnsafeMutableRawPointer?
  internal var _length: Int

  internal init(bytes: UnsafeRawPointer?, length: Int) {
    __TestDataStorage.liveCount += 1
    self._length = length
    if length > 0 {
      let ptr = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 8)
      if let src = bytes {
        ptr.copyMemory(from: src, byteCount: length)
      }
      self._bytes = ptr
    } else {
      self._bytes = nil
    }
  }

  deinit {
    _bytes?.deallocate()
    __TestDataStorage.liveCount -= 1
  }
}

@usableFromInline
internal final class _TestRangeRef {
  internal static var liveCount: Int = 0
  internal var range: Range<Int>

  internal init(_ range: Range<Int>) {
    _TestRangeRef.liveCount += 1
    self.range = range
  }

  deinit {
    _TestRangeRef.liveCount -= 1
  }
}

@frozen
public struct TestFrozenData {
  @usableFromInline
  @frozen
  internal struct InlineData {
    @usableFromInline
    internal typealias Buffer = (
      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
      UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )
    @usableFromInline internal var bytes: Buffer = (0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    @usableFromInline internal var length: UInt8 = 0

    internal init(_ src: [UInt8]) {
      self.length = UInt8(src.count)
      withUnsafeMutableBytes(of: &self.bytes) { dst in
        src.withUnsafeBytes { s in
          if src.count > 0, let b = dst.baseAddress, let sb = s.baseAddress {
            b.copyMemory(from: sb, byteCount: src.count)
          }
        }
      }
    }
  }

  @usableFromInline
  @frozen
  internal struct InlineSlice {
    @usableFromInline internal var slice: Range<Int32>
    @usableFromInline internal var storage: __TestDataStorage
  }

  @usableFromInline
  @frozen
  internal struct LargeSlice {
    @usableFromInline internal var slice: _TestRangeRef
    @usableFromInline internal var storage: __TestDataStorage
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

  public init(_ bytes: [UInt8]) {
    if bytes.isEmpty {
      self._representation = .empty
    } else if bytes.count <= 14 {
      self._representation = .inline(InlineData(bytes))
    } else {
      let storage = bytes.withUnsafeBytes { raw in
        __TestDataStorage(bytes: raw.baseAddress, length: bytes.count)
      }
      self._representation = .slice(InlineSlice(slice: 0..<Int32(bytes.count), storage: storage))
    }
  }

  public static func makeLarge(_ bytes: [UInt8]) -> TestFrozenData {
    let storage = bytes.withUnsafeBytes { raw in
      __TestDataStorage(bytes: raw.baseAddress, length: bytes.count)
    }
    let ref = _TestRangeRef(0..<bytes.count)
    var d = TestFrozenData()
    d._representation = .large(LargeSlice(slice: ref, storage: storage))
    return d
  }

  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    switch _representation {
    case .empty:
      return try body(UnsafeRawBufferPointer(start: nil, count: 0))
    case .inline(let inline):
      var copy = inline.bytes
      let n = Int(inline.length)
      return try Swift.withUnsafeBytes(of: &copy) { raw in
        return try body(UnsafeRawBufferPointer(start: raw.baseAddress, count: n))
      }
    case .slice(let slice):
      return try withExtendedLifetime(slice.storage) {
        let start = slice.storage._bytes?.advanced(by: Int(slice.slice.lowerBound))
        let count = Int(slice.slice.upperBound) - Int(slice.slice.lowerBound)
        return try body(UnsafeRawBufferPointer(start: start, count: count))
      }
    case .large(let large):
      return try withExtendedLifetime(large.storage) {
        let start = large.storage._bytes?.advanced(by: large.slice.range.lowerBound)
        return try body(UnsafeRawBufferPointer(start: start, count: large.slice.range.count))
      }
    }
  }
}

import Darwin
import Foundation

typealias SwiftRetainFn = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer
typealias SwiftReleaseFn = @convention(c) (UnsafeMutableRawPointer) -> Void

let rawSwiftRetain: SwiftRetainFn = unsafeBitCast(
  dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_retain")!,
  to: SwiftRetainFn.self
)
let rawSwiftRelease: SwiftReleaseFn = unsafeBitCast(
  dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_release")!,
  to: SwiftReleaseFn.self
)

/* Exact mirror of Apple macOS arm64 Swift 5 inlined Data release (x1 >> 62). */
func simulateInlinedRelease(_ w0: UInt64, _ w1: UInt64) {
  let tag = w1 >> 62
  let ptrMask: UInt64 = 0x3fff_ffff_ffff_ffff
  if tag == 2 {
    rawSwiftRelease(UnsafeMutableRawPointer(bitPattern: UInt(w0))!)
    rawSwiftRelease(UnsafeMutableRawPointer(bitPattern: UInt(w1 & ptrMask))!)
  } else if tag == 1 {
    rawSwiftRelease(UnsafeMutableRawPointer(bitPattern: UInt(w1 & ptrMask))!)
  }
}

func simulateInlinedRetain(_ w0: UInt64, _ w1: UInt64) {
  let tag = w1 >> 62
  let ptrMask: UInt64 = 0x3fff_ffff_ffff_ffff
  if tag == 2 {
    _ = rawSwiftRetain(UnsafeMutableRawPointer(bitPattern: UInt(w0))!)
    _ = rawSwiftRetain(UnsafeMutableRawPointer(bitPattern: UInt(w1 & ptrMask))!)
  } else if tag == 1 {
    _ = rawSwiftRetain(UnsafeMutableRawPointer(bitPattern: UInt(w1 & ptrMask))!)
  }
}

func wordsOf(_ d: TestFrozenData) -> (UInt64, UInt64) {
  var copy = d
  return withUnsafeBytes(of: &copy) { buf in
    precondition(buf.count == 16)
    let w = buf.bindMemory(to: UInt64.self)
    return (w[0], w[1])
  }
}

precondition(MemoryLayout<TestFrozenData>.size == 16)
precondition(MemoryLayout<TestFrozenData>.stride == 16)
precondition(MemoryLayout<TestFrozenData>.alignment == 8)

/* 1. Empty: tag == 3, w0 == 0, w1 == 0xc000000000000000 */
do {
  let d = TestFrozenData()
  let (w0, w1) = wordsOf(d)
  precondition(w0 == 0)
  precondition(w1 == 0xc000_0000_0000_0000)
  precondition((w1 >> 62) == 3)
  simulateInlinedRetain(w0, w1)
  simulateInlinedRelease(w0, w1)
}

/* 2. Inline (3 bytes and 14 bytes): tag == 0, length in byte 14 */
do {
  let d3 = TestFrozenData([0x11, 0x22, 0x33])
  let (w0, w1) = wordsOf(d3)
  precondition(w0 == 0x0000_0000_0033_2211)
  precondition(w1 == 0x0003_0000_0000_0000)
  precondition((w1 >> 62) == 0)
  simulateInlinedRetain(w0, w1)
  simulateInlinedRelease(w0, w1)

  let d14 = TestFrozenData(Array(0..<14))
  let (a0, a1) = wordsOf(d14)
  precondition(a0 == 0x0706_0504_0302_0100)
  precondition(a1 == 0x000e_0d0c_0b0a_0908)
  precondition((a1 >> 62) == 0)
}

/* 3. InlineSlice (32 bytes): tag == 1, single ref in w1 & mask, zero leaks */
do {
  precondition(__TestDataStorage.liveCount == 0)
  let d32 = TestFrozenData([UInt8](repeating: 0xAA, count: 32))
  precondition(__TestDataStorage.liveCount == 1)
  let (w0, w1) = wordsOf(d32)
  precondition(w0 == (UInt64(32) << 32))
  precondition((w1 >> 62) == 1)
  simulateInlinedRetain(w0, w1)
  simulateInlinedRelease(w0, w1)
}
precondition(__TestDataStorage.liveCount == 0)

/* 4. LargeSlice: tag == 2, two refs (w0 and w1 & mask), zero leaks */
do {
  precondition(__TestDataStorage.liveCount == 0)
  precondition(_TestRangeRef.liveCount == 0)
  let dl = TestFrozenData.makeLarge([UInt8](repeating: 0x55, count: 64))
  precondition(__TestDataStorage.liveCount == 1)
  precondition(_TestRangeRef.liveCount == 1)
  let (w0, w1) = wordsOf(dl)
  precondition((w1 >> 62) == 2)
  simulateInlinedRetain(w0, w1)
  simulateInlinedRelease(w0, w1)
}
precondition(__TestDataStorage.liveCount == 0)
precondition(_TestRangeRef.liveCount == 0)

/* 5. Ephemeral withUnsafeBytes lifetime (storage MUST stay alive during closure) */
do {
  precondition(__TestDataStorage.liveCount == 0)
  let sum: Int = TestFrozenData([UInt8](repeating: 0x2A, count: 48)).withUnsafeBytes { buf in
    precondition(__TestDataStorage.liveCount == 1)
    precondition(buf.count == 48)
    return buf.reduce(0) { $0 + Int($1) }
  }
  precondition(sum == 48 * 0x2A)
  precondition(__TestDataStorage.liveCount == 0)

  let largeSum: Int = TestFrozenData.makeLarge([UInt8](repeating: 0x05, count: 64)).withUnsafeBytes { buf in
    precondition(__TestDataStorage.liveCount == 1)
    precondition(buf.count == 64)
    return buf.reduce(0) { $0 + Int($1) }
  }
  precondition(largeSum == 64 * 5)
  precondition(__TestDataStorage.liveCount == 0)
  precondition(_TestRangeRef.liveCount == 0)
}

/* 6. TimeZone(secondsFromGMT:) out-of-range returns nil cleanly */
do {
  precondition(TimeZone(secondsFromGMT: 999_999) == nil)
  precondition(TimeZone(secondsFromGMT: -999_999) == nil)
  precondition(TimeZone(secondsFromGMT: 32_400) != nil)
}

print("t_data_abi: PASS")
