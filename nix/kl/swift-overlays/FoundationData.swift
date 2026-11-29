/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible @frozen 16-byte Foundation.Data layout,
 * ContiguousBytes, DataProtocol, __DataStorage, and Data.RangeReference.
 *
 * On 64-bit Darwin, Data._Representation occupies 16 bytes with top-2-bit tag
 * in the second word (x1 >> 62):
 *   0: inline (up to 14 bytes + 1 length byte, no heap refs)
 *   1: slice  (Range<Int32> in x0 + __DataStorage ref in x1 & 0x3fffffffffffffff)
 *   2: large  (RangeReference ref in x0 + __DataStorage ref in x1 & 0x3fffffffffffffff)
 *   3: empty  (w0 = 0, w1 = 0xc000000000000000, no heap refs)
 */

@_exported import Foundation

public protocol ContiguousBytes {
  func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R
}

public protocol DataProtocol: RandomAccessCollection where Element == UInt8 {
  associatedtype Regions: BidirectionalCollection where Regions.Element: DataProtocol, Regions.Element: ContiguousBytes
  var regions: Regions { get }
}

extension UnsafeRawBufferPointer: ContiguousBytes {
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    return try body(self)
  }
}

extension Array: ContiguousBytes where Element == UInt8 {
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    return try self.withUnsafeBufferPointer { buf in
      return try body(UnsafeRawBufferPointer(buf))
    }
  }
}

extension ArraySlice: ContiguousBytes where Element == UInt8 {
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    return try self.withUnsafeBufferPointer { buf in
      return try body(UnsafeRawBufferPointer(buf))
    }
  }
}

extension ArraySlice where Element == UInt8 {
  public var regions: CollectionOfOne<ArraySlice<UInt8>> {
    return CollectionOfOne(self)
  }
}

extension CollectionOfOne: ContiguousBytes where Element == UInt8 {
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    var elem = self[startIndex]
    return try Swift.withUnsafeBytes(of: &elem, body)
  }
}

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
  internal var _deallocator: ((UnsafeMutableRawPointer, Int) -> Void)?

  @usableFromInline
  internal init(length: Int) {
    let clamped = max(0, length)
    self._length = clamped
    self._capacity = clamped
    self._offset = 0
    self._deallocator = nil
    if clamped > 0 {
      let ptr = UnsafeMutableRawPointer.allocate(byteCount: clamped, alignment: 8)
      ptr.initializeMemory(as: UInt8.self, repeating: 0, count: clamped)
      self._bytes = ptr
    } else {
      self._bytes = nil
    }
  }

  @usableFromInline
  internal init(bytes: UnsafeRawPointer?, length: Int) {
    let clamped = max(0, length)
    self._length = clamped
    self._capacity = clamped
    self._offset = 0
    self._deallocator = nil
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

  @usableFromInline
  internal init(
    bytes: UnsafeMutableRawPointer?,
    length: Int,
    copy: Bool,
    deallocator: ((UnsafeMutableRawPointer, Int) -> Void)?,
    offset: Int
  ) {
    let clamped = max(0, length)
    self._length = clamped
    self._capacity = clamped
    self._offset = offset
    if copy {
      self._deallocator = nil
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
    } else {
      self._bytes = bytes
      self._deallocator = deallocator
    }
  }

  internal func ensureCapacity(_ minCap: Int) {
    guard minCap > _capacity else { return }
    let newCap = max(minCap, max(16, _capacity * 2))
    let newBuf = UnsafeMutableRawPointer.allocate(byteCount: newCap, alignment: 8)
    if let old = _bytes, _length > 0 {
      newBuf.copyMemory(from: old, byteCount: _length)
    }
    if let old = _bytes {
      if let dealloc = _deallocator {
        dealloc(old, _length)
        _deallocator = nil
      } else {
        old.deallocate()
      }
    }
    _bytes = newBuf
    _capacity = newCap
  }

  internal func mutableCopy(in range: Range<Int>) -> __DataStorage {
    let subLen = max(0, range.count)
    let startOff = max(0, range.lowerBound - _offset)
    if subLen == 0 || _bytes == nil {
      return __DataStorage(length: 0)
    }
    return withExtendedLifetime(self) {
      let src = _bytes?.advanced(by: startOff)
      return __DataStorage(bytes: src, length: subLen)
    }
  }

  deinit {
    if let ptr = _bytes {
      if let dealloc = _deallocator {
        dealloc(ptr, _length)
      } else {
        ptr.deallocate()
      }
    }
  }
}

@frozen
public struct Data: ContiguousBytes, DataProtocol, RandomAccessCollection, MutableCollection, RangeReplaceableCollection {
  public typealias Index = Int
  public typealias Element = UInt8
  public typealias Regions = CollectionOfOne<Data>

  @usableFromInline
  internal final class RangeReference {
    @usableFromInline
    internal var range: Range<Int>

    @usableFromInline
    internal init(_ range: Range<Int>) {
      self.range = range
    }
  }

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

    internal func byte(at index: Int) -> UInt8 {
      var copy = self.bytes
      return Swift.withUnsafeBytes(of: &copy) { raw in
        return raw[index]
      }
    }

    internal mutating func setByte(_ value: UInt8, at index: Int) {
      withUnsafeMutableBytes(of: &self.bytes) { raw in
        raw[index] = value
      }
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

    internal var upperBound: Int {
      return Int(slice.upperBound)
    }

    @usableFromInline
    internal mutating func ensureUniqueReference() {
      if !isKnownUniquelyReferenced(&storage) {
        let lo = lowerBound
        let hi = upperBound
        storage = storage.mutableCopy(in: lo..<hi)
        slice = 0..<Int32(hi - lo)
      }
    }
  }

  @usableFromInline
  @frozen
  internal struct LargeSlice {
    @usableFromInline
    internal var slice: RangeReference

    @usableFromInline
    internal var storage: __DataStorage

    internal init(slice: RangeReference, storage: __DataStorage) {
      self.slice = slice
      self.storage = storage
    }

    internal var count: Int {
      return slice.range.count
    }

    internal var lowerBound: Int {
      return slice.range.lowerBound
    }

    internal var upperBound: Int {
      return slice.range.upperBound
    }

    @usableFromInline
    internal mutating func ensureUniqueReference() {
      if !isKnownUniquelyReferenced(&storage) {
        let r = slice.range
        storage = storage.mutableCopy(in: r)
        slice = RangeReference(0..<r.count)
      } else if !isKnownUniquelyReferenced(&slice) {
        slice = RangeReference(slice.range)
      }
    }
  }

  @usableFromInline
  @frozen
  internal enum _Representation {
    case empty
    case inline(InlineData)
    case slice(InlineSlice)
    case large(LargeSlice)

    internal var startIndex: Int {
      switch self {
      case .empty, .inline: return 0
      case .slice(let s): return s.lowerBound
      case .large(let l): return l.lowerBound
      }
    }

    internal var endIndex: Int {
      switch self {
      case .empty: return 0
      case .inline(let i): return i.count
      case .slice(let s): return s.upperBound
      case .large(let l): return l.upperBound
      }
    }

    internal var count: Int {
      return endIndex - startIndex
    }

    internal func toMaterializedBytes() -> [UInt8] {
      let c = count
      if c == 0 { return [] }
      var arr = [UInt8](repeating: 0, count: c)
      switch self {
      case .empty:
        return []
      case .inline(let inline):
        inline.withUnsafeBytes { raw in
          if let src = raw.baseAddress {
            arr.withUnsafeMutableBytes { dst in
              dst.baseAddress?.copyMemory(from: src, byteCount: c)
            }
          }
        }
      case .slice(let slice):
        withExtendedLifetime(slice.storage) {
          let off = slice.lowerBound - slice.storage._offset
          if let src = slice.storage._bytes?.advanced(by: off) {
            arr.withUnsafeMutableBytes { dst in
              dst.baseAddress?.copyMemory(from: src, byteCount: c)
            }
          }
        }
      case .large(let large):
        withExtendedLifetime(large.storage) {
          let off = large.lowerBound - large.storage._offset
          if let src = large.storage._bytes?.advanced(by: off) {
            arr.withUnsafeMutableBytes { dst in
              dst.baseAddress?.copyMemory(from: src, byteCount: c)
            }
          }
        }
      }
      return arr
    }

    internal static func fromBytes(_ bytes: [UInt8]) -> _Representation {
      let n = bytes.count
      if n == 0 { return .empty }
      return bytes.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return .empty }
        if n <= InlineData.maxCapacity {
          return .inline(InlineData(bytes: base, count: n))
        } else if n <= Int(Int32.max) {
          let st = __DataStorage(bytes: base, length: n)
          return .slice(InlineSlice(slice: 0..<Int32(n), storage: st))
        } else {
          let st = __DataStorage(bytes: base, length: n)
          return .large(LargeSlice(slice: RangeReference(0..<n), storage: st))
        }
      }
    }

    @usableFromInline
    internal mutating func reserveCapacity(_ minimumCapacity: Int) {
      guard minimumCapacity > InlineData.maxCapacity else { return }
      switch self {
      case .empty:
        let st = __DataStorage(length: 0)
        st.ensureCapacity(minimumCapacity)
        self = .slice(InlineSlice(slice: 0..<0, storage: st))
      case .inline(let inline):
        let c = inline.count
        let st = __DataStorage(length: 0)
        st.ensureCapacity(Swift.max(minimumCapacity, c))
        if c > 0 {
          inline.withUnsafeBytes { raw in
            if let src = raw.baseAddress, let dst = st._bytes {
              dst.copyMemory(from: src, byteCount: c)
            }
          }
          st._length = c
        }
        self = .slice(InlineSlice(slice: 0..<Int32(c), storage: st))
      case .slice(var s):
        self = .empty
        s.ensureUniqueReference()
        s.storage.ensureCapacity(minimumCapacity)
        self = .slice(s)
      case .large(var l):
        self = .empty
        l.ensureUniqueReference()
        l.storage.ensureCapacity(minimumCapacity)
        self = .large(l)
      }
    }

    @usableFromInline
    internal mutating func append(contentsOf buffer: UnsafeRawBufferPointer) {
      let addCount = buffer.count
      if addCount == 0 { return }
      guard let srcBase = buffer.baseAddress else { return }

      switch self {
      case .empty:
        if addCount <= InlineData.maxCapacity {
          self = .inline(InlineData(bytes: srcBase, count: addCount))
        } else if addCount <= Int(Int32.max) {
          let st = __DataStorage(bytes: srcBase, length: addCount)
          self = .slice(InlineSlice(slice: 0..<Int32(addCount), storage: st))
        } else {
          let st = __DataStorage(bytes: srcBase, length: addCount)
          self = .large(LargeSlice(slice: RangeReference(0..<addCount), storage: st))
        }
      case .inline(var inline):
        let oldCount = inline.count
        let newCount = oldCount + addCount
        if newCount <= InlineData.maxCapacity {
          withUnsafeMutableBytes(of: &inline.bytes) { dst in
            if let dstBase = dst.baseAddress {
              dstBase.advanced(by: oldCount).copyMemory(from: srcBase, byteCount: addCount)
            }
          }
          inline.length = UInt8(newCount)
          self = .inline(inline)
        } else {
          let st = __DataStorage(length: 0)
          st.ensureCapacity(newCount)
          if let dstBase = st._bytes {
            if oldCount > 0 {
              inline.withUnsafeBytes { oldRaw in
                if let oldBase = oldRaw.baseAddress {
                  dstBase.copyMemory(from: oldBase, byteCount: oldCount)
                }
              }
            }
            dstBase.advanced(by: oldCount).copyMemory(from: srcBase, byteCount: addCount)
          }
          st._length = newCount
          if newCount <= Int(Int32.max) {
            self = .slice(InlineSlice(slice: 0..<Int32(newCount), storage: st))
          } else {
            self = .large(LargeSlice(slice: RangeReference(0..<newCount), storage: st))
          }
        }
      case .slice(var s):
        self = .empty
        var tempCopy: [UInt8]? = nil
        if let oldPtr = s.storage._bytes {
          let srcAddr = UInt(bitPattern: srcBase)
          let bufStart = UInt(bitPattern: oldPtr)
          let bufEnd = bufStart &+ UInt(s.storage._capacity)
          if srcAddr >= bufStart && srcAddr < bufEnd {
            tempCopy = Array(buffer)
          }
        }
        s.ensureUniqueReference()
        let endOff = s.upperBound - s.storage._offset
        let newEndOff = endOff + addCount
        s.storage.ensureCapacity(newEndOff)
        withExtendedLifetime(s.storage) {
          if let dst = s.storage._bytes?.advanced(by: endOff) {
            if let copy = tempCopy {
              copy.withUnsafeBytes { cRaw in
                if let cBase = cRaw.baseAddress {
                  dst.copyMemory(from: cBase, byteCount: addCount)
                }
              }
            } else {
              dst.copyMemory(from: srcBase, byteCount: addCount)
            }
          }
        }
        if newEndOff > s.storage._length {
          s.storage._length = newEndOff
        }
        let newUpper = s.upperBound + addCount
        if newUpper <= Int(Int32.max) {
          s.slice = Int32(s.lowerBound)..<Int32(newUpper)
          self = .slice(s)
        } else {
          self = .large(LargeSlice(slice: RangeReference(s.lowerBound..<newUpper), storage: s.storage))
        }
      case .large(var l):
        self = .empty
        var tempCopy: [UInt8]? = nil
        if let oldPtr = l.storage._bytes {
          let srcAddr = UInt(bitPattern: srcBase)
          let bufStart = UInt(bitPattern: oldPtr)
          let bufEnd = bufStart &+ UInt(l.storage._capacity)
          if srcAddr >= bufStart && srcAddr < bufEnd {
            tempCopy = Array(buffer)
          }
        }
        l.ensureUniqueReference()
        let endOff = l.upperBound - l.storage._offset
        let newEndOff = endOff + addCount
        l.storage.ensureCapacity(newEndOff)
        withExtendedLifetime(l.storage) {
          if let dst = l.storage._bytes?.advanced(by: endOff) {
            if let copy = tempCopy {
              copy.withUnsafeBytes { cRaw in
                if let cBase = cRaw.baseAddress {
                  dst.copyMemory(from: cBase, byteCount: addCount)
                }
              }
            } else {
              dst.copyMemory(from: srcBase, byteCount: addCount)
            }
          }
        }
        if newEndOff > l.storage._length {
          l.storage._length = newEndOff
        }
        l.slice.range = l.lowerBound..<(l.upperBound + addCount)
        self = .large(l)
      }
    }

    @usableFromInline
    internal mutating func setByte(_ newValue: UInt8, at index: Int) {
      switch self {
      case .empty:
        preconditionFailure("Data index out of range")
      case .inline(var inline):
        inline.setByte(newValue, at: index)
        self = .inline(inline)
      case .slice(var s):
        self = .empty
        let rel = index - s.lowerBound
        s.ensureUniqueReference()
        let off = (s.lowerBound + rel) - s.storage._offset
        withExtendedLifetime(s.storage) {
          s.storage._bytes!.storeBytes(of: newValue, toByteOffset: off, as: UInt8.self)
        }
        self = .slice(s)
      case .large(var l):
        self = .empty
        let rel = index - l.lowerBound
        l.ensureUniqueReference()
        let off = (l.lowerBound + rel) - l.storage._offset
        withExtendedLifetime(l.storage) {
          l.storage._bytes!.storeBytes(of: newValue, toByteOffset: off, as: UInt8.self)
        }
        self = .large(l)
      }
    }

    @usableFromInline
    internal mutating func replaceSubrange(
      _ subrange: Range<Int>,
      with bytes: UnsafeRawPointer?,
      count cnt: Int
    ) {
      let baseIdx = startIndex
      let relLo = Swift.max(0, subrange.lowerBound - baseIdx)
      let relHi = Swift.max(relLo, Swift.min(count, subrange.upperBound - baseIdx))
      var flat = toMaterializedBytes()
      var replacement = [UInt8](repeating: 0, count: Swift.max(0, cnt))
      if cnt > 0, let src = bytes {
        replacement.withUnsafeMutableBytes { dst in
          dst.baseAddress?.copyMemory(from: src, byteCount: cnt)
        }
      }
      flat.replaceSubrange(relLo..<relHi, with: replacement)
      self = _Representation.fromBytes(flat)
    }

    @usableFromInline
    internal subscript(bounds: Range<Int>) -> Data {
      let baseIdx = startIndex
      let relLo = Swift.max(0, bounds.lowerBound - baseIdx)
      let relHi = Swift.max(relLo, Swift.min(count, bounds.upperBound - baseIdx))
      let subLen = relHi - relLo
      if subLen == 0 {
        return Data()
      }
      let flat = toMaterializedBytes()
      let slice = Array(flat[relLo..<relHi])
      return Data(_representation: _Representation.fromBytes(slice))
    }
  }

  public struct Iterator: IteratorProtocol {
    internal var _data: Data
    internal var _index: Int

    public init(_ data: Data, at index: Int) {
      self._data = data
      self._index = index
    }

    public mutating func next() -> UInt8? {
      guard _index < _data.endIndex else {
        return nil
      }
      let b = _data[_index]
      _index += 1
      return b
    }
  }

  @usableFromInline
  internal var _representation: _Representation

  internal init(_representation: _Representation) {
    self._representation = _representation
  }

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
      let rangeRef = RangeReference(0..<count)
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
      let rangeRef = RangeReference(0..<count)
      self._representation = .large(LargeSlice(slice: rangeRef, storage: storage))
    }
  }

  public init<S: Sequence>(_ elements: S) where S.Element == UInt8 {
    let arr = Array(elements)
    self._representation = _Representation.fromBytes(arr)
  }

  public init(contentsOf url: __shared URL, options: NSDataReadingOptions = []) throws {
    var nsErr: NSError?
    guard let nsData = NSData.dataWithContents(of: url._bridgeToObjectiveC(), options: options, error: &nsErr) else {
      if let err = nsErr {
        throw _convertNSErrorToError(err)
      }
      throw CocoaError(.fileReadUnknown)
    }
    self = Data._unconditionallyBridgeFromObjectiveC(nsData)
  }

  public init?(base64Encoded base64String: __shared String, options: NSDataBase64DecodingOptions = []) {
    guard let nsData = NSData(base64EncodedString: base64String._bridgeToObjectiveC(), options: options) else {
      return nil
    }
    self = Data._unconditionallyBridgeFromObjectiveC(nsData)
  }

  public var startIndex: Int { return _representation.startIndex }
  public var endIndex: Int { return _representation.endIndex }
  public var count: Int { return _representation.count }
  public var isEmpty: Bool { return count == 0 }
  public var regions: CollectionOfOne<Data> { return CollectionOfOne(self) }

  public subscript(index: Int) -> UInt8 {
    get {
      precondition(index >= startIndex && index < endIndex, "Data index out of range")
      switch _representation {
      case .empty:
        preconditionFailure("Data index out of range")
      case .inline(let inline):
        return inline.byte(at: index)
      case .slice(let s):
        return withExtendedLifetime(s.storage) {
          let off = index - s.storage._offset
          return s.storage._bytes!.load(fromByteOffset: off, as: UInt8.self)
        }
      case .large(let l):
        return withExtendedLifetime(l.storage) {
          let off = index - l.storage._offset
          return l.storage._bytes!.load(fromByteOffset: off, as: UInt8.self)
        }
      }
    }
    set {
      precondition(index >= startIndex && index < endIndex, "Data index out of range")
      _representation.setByte(newValue, at: index)
    }
  }

  public func makeIterator() -> Iterator {
    return Iterator(self, at: startIndex)
  }

  public func _copyContents(
    initializing buffer: UnsafeMutableBufferPointer<UInt8>
  ) -> (Iterator, UnsafeMutableBufferPointer<UInt8>.Index) {
    let n = Swift.min(count, buffer.count)
    if n > 0, let dst = buffer.baseAddress {
      withUnsafeBytes { raw in
        if let src = raw.baseAddress {
          UnsafeMutableRawPointer(dst).copyMemory(from: src, byteCount: n)
        }
      }
    }
    return (Iterator(self, at: startIndex + n), n)
  }

  public mutating func append(_ other: Data) {
    other.withUnsafeBytes { raw in
      _representation.append(contentsOf: raw)
    }
  }

  public mutating func replaceSubrange<C: Collection>(
    _ subrange: Range<Int>,
    with newElements: C
  ) where C.Element == UInt8 {
    let arr = Array(newElements)
    arr.withUnsafeBytes { raw in
      _representation.replaceSubrange(subrange, with: raw.baseAddress, count: arr.count)
    }
  }

  public func subdata(in range: Range<Int>) -> Data {
    return _representation[range]
  }

  public func range(
    of dataToFind: Data,
    options: NSDataSearchOptions = [],
    in range: Range<Int>? = nil
  ) -> Range<Int>? {
    let searchRange = range ?? (startIndex..<endIndex)
    let needle = dataToFind._representation.toMaterializedBytes()
    if needle.isEmpty {
      return nil
    }
    let haystack = self._representation.toMaterializedBytes()
    let base = startIndex
    let lo = Swift.max(0, searchRange.lowerBound - base)
    let hi = Swift.min(haystack.count, searchRange.upperBound - base)
    if hi - lo < needle.count {
      return nil
    }
    let backwards = options.contains(.backwards)
    let anchored = options.contains(.anchored)
    if anchored {
      let start = backwards ? (hi - needle.count) : lo
      if haystack[start..<(start + needle.count)].elementsEqual(needle) {
        return (base + start)..<(base + start + needle.count)
      }
      return nil
    }
    if backwards {
      var i = hi - needle.count
      while i >= lo {
        if haystack[i..<(i + needle.count)].elementsEqual(needle) {
          return (base + i)..<(base + i + needle.count)
        }
        i -= 1
      }
    } else {
      for i in lo...(hi - needle.count) {
        if haystack[i..<(i + needle.count)].elementsEqual(needle) {
          return (base + i)..<(base + i + needle.count)
        }
      }
    }
    return nil
  }

  public func base64EncodedString(options: NSDataBase64EncodingOptions = []) -> String {
    let ns = _bridgeToObjectiveC()
    return String._unconditionallyBridgeFromObjectiveC(ns.base64EncodedString(options: options))
  }

  public func write(to url: URL, options: NSDataWritingOptions = []) throws {
    let ns = _bridgeToObjectiveC()
    var nsErr: NSError?
    if !ns.write(to: url._bridgeToObjectiveC(), options: options, error: &nsErr) {
      if let err = nsErr {
        throw _convertNSErrorToError(err)
      }
      throw CocoaError(.fileWriteUnknown)
    }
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
        let start = slice.storage._bytes?.advanced(by: slice.lowerBound - slice.storage._offset)
        return try body(UnsafeRawBufferPointer(start: start, count: slice.count))
      }
    case .large(let large):
      return try withExtendedLifetime(large.storage) {
        let start = large.storage._bytes?.advanced(by: large.lowerBound - large.storage._offset)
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

extension Data: Codable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let b64 = try? container.decode(String.self),
       let decoded = Data(base64Encoded: b64) {
      self = decoded
      return
    }
    let arr = try container.decode([UInt8].self)
    self = Data(arr)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(base64EncodedString())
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
        let start = slice.storage._bytes?.advanced(by: slice.lowerBound - slice.storage._offset)
        return NSData(bytes: start, length: slice.count)
      }
    case .large(let large):
      return withExtendedLifetime(large.storage) {
        let start = large.storage._bytes?.advanced(by: large.lowerBound - large.storage._offset)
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
