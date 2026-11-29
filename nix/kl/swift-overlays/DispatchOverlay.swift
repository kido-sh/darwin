/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible Dispatch overlay
 * (DispatchQueue, DispatchGroup, DispatchSource, DispatchWorkItem,
 *  DispatchSemaphore, DispatchTime, DispatchQoS, DispatchData).
 */

@_exported import Dispatch
import Combine

private let kDispatchTimeForever: UInt64 = ~0
private let kNsPerSecDouble: Double = 1_000_000_000.0
private let kNsPerSecInt64: Int64 = 1_000_000_000
private let kNsPerMsInt64: Int64 = 1_000_000
private let kNsPerUsInt64: Int64 = 1_000

/* --- DispatchTime / DispatchTimeInterval / DispatchTimeoutResult --- */

public struct DispatchTime: Comparable {
  public let rawValue: dispatch_time_t

  public static func now() -> DispatchTime {
    return DispatchTime(uptimeNanoseconds: kido_dispatch_time_now())
  }

  public static let distantFuture = DispatchTime(uptimeNanoseconds: kDispatchTimeForever)

  public init(uptimeNanoseconds: UInt64) {
    self.rawValue = uptimeNanoseconds
  }

  public var uptimeNanoseconds: UInt64 {
    return self.rawValue
  }

  public static func == (lhs: DispatchTime, rhs: DispatchTime) -> Bool {
    return lhs.rawValue == rhs.rawValue
  }

  public static func < (lhs: DispatchTime, rhs: DispatchTime) -> Bool {
    if lhs.rawValue == kDispatchTimeForever {
      return false
    }
    if rhs.rawValue == kDispatchTimeForever {
      return true
    }
    return lhs.rawValue < rhs.rawValue
  }
}

public enum DispatchTimeInterval: Equatable {
  case seconds(Int)
  case milliseconds(Int)
  case microseconds(Int)
  case nanoseconds(Int)
  case never

  internal var _nanoseconds: Int64? {
    switch self {
    case .seconds(let n):
      let (res, overflow) = Int64(n).multipliedReportingOverflow(by: kNsPerSecInt64)
      return overflow ? (n < 0 ? Int64.min : Int64.max) : res
    case .milliseconds(let n):
      let (res, overflow) = Int64(n).multipliedReportingOverflow(by: kNsPerMsInt64)
      return overflow ? (n < 0 ? Int64.min : Int64.max) : res
    case .microseconds(let n):
      let (res, overflow) = Int64(n).multipliedReportingOverflow(by: kNsPerUsInt64)
      return overflow ? (n < 0 ? Int64.min : Int64.max) : res
    case .nanoseconds(let n):
      return Int64(n)
    case .never:
      return nil
    }
  }
}

public func + (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
  guard let delta = interval._nanoseconds else {
    return .distantFuture
  }
  return DispatchTime(uptimeNanoseconds: kido_dispatch_time_add(time.rawValue, delta))
}

public func - (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
  guard let delta = interval._nanoseconds else {
    return .distantFuture
  }
  let neg = (delta == Int64.min) ? Int64.max : -delta
  return DispatchTime(uptimeNanoseconds: kido_dispatch_time_add(time.rawValue, neg))
}

public func + (time: DispatchTime, seconds: Double) -> DispatchTime {
  if seconds.isNaN {
    return .distantFuture
  }
  let ns = seconds * kNsPerSecDouble
  if !ns.isFinite {
    return seconds > 0 ? .distantFuture : DispatchTime(uptimeNanoseconds: kido_dispatch_time_add(time.rawValue, Int64.min))
  }
  if ns >= Double(Int64.max) {
    return .distantFuture
  }
  let delta = ns <= Double(Int64.min) ? Int64.min : Int64(ns)
  return DispatchTime(uptimeNanoseconds: kido_dispatch_time_add(time.rawValue, delta))
}

public func - (time: DispatchTime, seconds: Double) -> DispatchTime {
  return time + (-seconds)
}

@frozen
public enum DispatchTimeoutResult: Equatable {
  case success
  case timedOut

  public static func == (lhs: DispatchTimeoutResult, rhs: DispatchTimeoutResult) -> Bool {
    switch (lhs, rhs) {
    case (.success, .success), (.timedOut, .timedOut):
      return true
    default:
      return false
    }
  }
}

/* --- DispatchQoS / DispatchWorkItemFlags --- */

public struct DispatchQoS: Equatable {
  public let qosClass: QoSClass
  public let relativePriority: Int

  public static let background = DispatchQoS(qosClass: .background, relativePriority: 0)
  public static let utility = DispatchQoS(qosClass: .utility, relativePriority: 0)
  public static let `default` = DispatchQoS(qosClass: .default, relativePriority: 0)
  public static let userInitiated = DispatchQoS(qosClass: .userInitiated, relativePriority: 0)
  public static let userInteractive = DispatchQoS(qosClass: .userInteractive, relativePriority: 0)
  public static let unspecified = DispatchQoS(qosClass: .unspecified, relativePriority: 0)

  public enum QoSClass {
    case background
    case utility
    case `default`
    case userInitiated
    case userInteractive
    case unspecified

    internal var _rawQoS: UInt32 {
      switch self {
      case .background: return 0x09
      case .utility: return 0x11
      case .default: return 0x15
      case .userInitiated: return 0x19
      case .userInteractive: return 0x21
      case .unspecified: return 0x00
      }
    }
  }

  public init(qosClass: QoSClass, relativePriority: Int) {
    self.qosClass = qosClass
    self.relativePriority = relativePriority
  }

  public static func == (lhs: DispatchQoS, rhs: DispatchQoS) -> Bool {
    return lhs.qosClass == rhs.qosClass && lhs.relativePriority == rhs.relativePriority
  }
}

public struct DispatchWorkItemFlags: OptionSet, RawRepresentable {
  public let rawValue: UInt

  public init(rawValue: UInt) {
    self.rawValue = rawValue
  }

  public static let barrier = DispatchWorkItemFlags(rawValue: 0x01)
  public static let detached = DispatchWorkItemFlags(rawValue: 0x02)
  public static let assignCurrentContext = DispatchWorkItemFlags(rawValue: 0x04)
  public static let noQoS = DispatchWorkItemFlags(rawValue: 0x08)
  public static let inheritQoS = DispatchWorkItemFlags(rawValue: 0x10)
  public static let enforceQoS = DispatchWorkItemFlags(rawValue: 0x20)
}

/* --- DispatchSpecificKey / DispatchWorkItem --- */

public final class DispatchSpecificKey<T> {
  public init() {}
}

internal final class _DispatchSpecificBox {
  internal let value: Any
  internal init(_ value: Any) {
    self.value = value
  }
}

private func _kidoSpecificDestructor(_ ptr: UnsafeMutableRawPointer?) {
  guard let p = ptr else { return }
  Unmanaged<_DispatchSpecificBox>.fromOpaque(p).release()
}

public class DispatchWorkItem {
  internal var _block: @convention(block) () -> Void

  public init(
    qos: DispatchQoS,
    flags: DispatchWorkItemFlags = [],
    block: @escaping @convention(block) () -> Void
  ) {
    self._block = kido_dispatch_block_create(
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      block
    )
  }

  public init(
    flags: DispatchWorkItemFlags = [],
    block: @escaping @convention(block) () -> Void
  ) {
    self._block = kido_dispatch_block_create(0, 0, flags.rawValue, block)
  }

  open func perform() {
    kido_dispatch_block_perform(_block)
  }

  open func wait() {
    _ = kido_dispatch_block_wait(_block, kDispatchTimeForever)
  }

  open func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
    return kido_dispatch_block_wait(_block, timeout.rawValue) == 0 ? .success : .timedOut
  }

  open func notify(
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    queue: DispatchQueue,
    execute: @escaping @convention(block) () -> Void
  ) {
    let wrapped = kido_dispatch_block_create(
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      execute
    )
    kido_dispatch_block_notify(_block, queue, wrapped)
  }

  open func notify(queue: DispatchQueue, execute: DispatchWorkItem) {
    kido_dispatch_block_notify(_block, queue, execute._block)
  }

  open func cancel() {
    kido_dispatch_block_cancel(_block)
  }

  open var isCancelled: Bool {
    return kido_dispatch_block_testcancel(_block) != 0
  }
}

/* --- DispatchData / DispatchDataIterator --- */

public struct DispatchDataIterator: IteratorProtocol {
  internal let _bytes: [UInt8]
  internal var _index: Int

  internal init(_ bytes: [UInt8]) {
    self._bytes = bytes
    self._index = 0
  }

  public mutating func next() -> UInt8? {
    guard _index < _bytes.count else {
      return nil
    }
    let b = _bytes[_index]
    _index += 1
    return b
  }
}

public struct DispatchData: RandomAccessCollection {
  public typealias Element = UInt8
  public typealias Index = Int
  public typealias Iterator = DispatchDataIterator

  internal var _wrapped: OS_dispatch_data

  public static let empty = DispatchData(_wrapped: kido_dispatch_data_empty())

  internal init(_wrapped: OS_dispatch_data) {
    self._wrapped = _wrapped
  }

  public init(bytes buffer: UnsafeRawBufferPointer) {
    self._wrapped = kido_dispatch_data_create(buffer.baseAddress, buffer.count)
  }

  public var count: Int {
    return Int(kido_dispatch_data_get_size(_wrapped))
  }

  public var startIndex: Int { return 0 }
  public var endIndex: Int { return count }

  private func _materializeBytes() -> [UInt8] {
    let n = count
    if n == 0 {
      return []
    }
    var buf = [UInt8](repeating: 0, count: n)
    buf.withUnsafeMutableBytes { dst in
      if let base = dst.baseAddress {
        kido_dispatch_data_copy_bytes(_wrapped, base, n)
      }
    }
    return buf
  }

  public subscript(index: Int) -> UInt8 {
    let bytes = _materializeBytes()
    return bytes[index]
  }

  public func makeIterator() -> DispatchDataIterator {
    return DispatchDataIterator(_materializeBytes())
  }
}

extension DispatchData: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = OS_dispatch_data

  public func _bridgeToObjectiveC() -> OS_dispatch_data {
    return _wrapped
  }

  public static func _forceBridgeFromObjectiveC(_ source: OS_dispatch_data, result: inout DispatchData?) {
    result = DispatchData(_wrapped: source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: OS_dispatch_data,
    result: inout DispatchData?
  ) -> Bool {
    result = DispatchData(_wrapped: source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: OS_dispatch_data?) -> DispatchData {
    guard let s = source else {
      return .empty
    }
    return DispatchData(_wrapped: s)
  }
}

/* --- DispatchQueue (extension OS_dispatch_queue) --- */

extension DispatchQueue {
  public struct Attributes: OptionSet {
    public let rawValue: UInt64
    public init(rawValue: UInt64) {
      self.rawValue = rawValue
    }
    public static let concurrent = Attributes(rawValue: 1 << 1)
    public static let initiallyInactive = Attributes(rawValue: 1 << 2)
  }

  public enum AutoreleaseFrequency {
    case inherit
    case workItem
    case never

    internal var _rawFreq: UInt32 {
      switch self {
      case .inherit: return 0
      case .workItem: return 1
      case .never: return 2
      }
    }
  }

  public struct SchedulerOptions {
    public var qos: DispatchQoS
    public var flags: DispatchWorkItemFlags
    public var group: DispatchGroup?

    public init(
      qos: DispatchQoS = .unspecified,
      flags: DispatchWorkItemFlags = [],
      group: DispatchGroup? = nil
    ) {
      self.qos = qos
      self.flags = flags
      self.group = group
    }
  }

  public struct SchedulerTimeType: Strideable, Comparable, Hashable {
    public var dispatchTime: DispatchTime

    public init(_ time: DispatchTime) {
      self.dispatchTime = time
    }

    public func distance(to other: SchedulerTimeType) -> Stride {
      let lhs = self.dispatchTime.rawValue
      let rhs = other.dispatchTime.rawValue
      if rhs >= lhs {
        let diff = rhs - lhs
        let clamped = diff >= UInt64(Int.max) ? Int.max : Int(diff)
        return Stride(.nanoseconds(clamped))
      }
      let diff = lhs - rhs
      let clamped = diff >= UInt64(Int.max) ? Int.min : -Int(diff)
      return Stride(.nanoseconds(clamped))
    }

    public func advanced(by n: Stride) -> SchedulerTimeType {
      return SchedulerTimeType(self.dispatchTime + DispatchTimeInterval.nanoseconds(n._nanoseconds))
    }

    public static func == (lhs: SchedulerTimeType, rhs: SchedulerTimeType) -> Bool {
      return lhs.dispatchTime == rhs.dispatchTime
    }

    public static func < (lhs: SchedulerTimeType, rhs: SchedulerTimeType) -> Bool {
      return lhs.dispatchTime < rhs.dispatchTime
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(dispatchTime.rawValue)
    }

    public struct Stride: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric,
      ExpressibleByFloatLiteral
    {
      public var magnitude: Int {
        return _nanoseconds == Int.min ? Int.max : abs(_nanoseconds)
      }
      internal var _nanoseconds: Int

      public init(_ value: DispatchTimeInterval) {
        self._nanoseconds = Int(value._nanoseconds ?? Int64.max)
      }

      public init(integerLiteral value: Int) {
        let (res, overflow) = value.multipliedReportingOverflow(by: Int(kNsPerSecInt64))
        self._nanoseconds = overflow ? (value < 0 ? Int.min : Int.max) : res
      }

      public init(floatLiteral value: Double) {
        let ns = value * kNsPerSecDouble
        if ns.isNaN || ns >= Double(Int.max) {
          self._nanoseconds = Int.max
        } else if ns <= Double(Int.min) {
          self._nanoseconds = Int.min
        } else {
          self._nanoseconds = Int(ns)
        }
      }

      public init?<T>(exactly source: T) where T: BinaryInteger {
        guard let v = Int(exactly: source) else { return nil }
        self._nanoseconds = v
      }

      public static func seconds(_ s: Int) -> Stride {
        return Stride(.seconds(s))
      }

      public static func seconds(_ s: Double) -> Stride {
        return Stride(floatLiteral: s)
      }

      public static func milliseconds(_ ms: Int) -> Stride {
        return Stride(.milliseconds(ms))
      }

      public static func microseconds(_ us: Int) -> Stride {
        return Stride(.microseconds(us))
      }

      public static func nanoseconds(_ ns: Int) -> Stride {
        return Stride(.nanoseconds(ns))
      }

      public static func == (lhs: Stride, rhs: Stride) -> Bool {
        return lhs._nanoseconds == rhs._nanoseconds
      }

      public static func < (lhs: Stride, rhs: Stride) -> Bool {
        return lhs._nanoseconds < rhs._nanoseconds
      }

      public static func + (lhs: Stride, rhs: Stride) -> Stride {
        let (res, overflow) = lhs._nanoseconds.addingReportingOverflow(rhs._nanoseconds)
        if overflow {
          return Stride(.nanoseconds(rhs._nanoseconds >= 0 ? Int.max : Int.min))
        }
        return Stride(.nanoseconds(res))
      }

      public static func - (lhs: Stride, rhs: Stride) -> Stride {
        let (res, overflow) = lhs._nanoseconds.subtractingReportingOverflow(rhs._nanoseconds)
        if overflow {
          return Stride(.nanoseconds(rhs._nanoseconds < 0 ? Int.max : Int.min))
        }
        return Stride(.nanoseconds(res))
      }

      public static func * (lhs: Stride, rhs: Stride) -> Stride {
        let (res, overflow) = lhs._nanoseconds.multipliedReportingOverflow(by: rhs._nanoseconds)
        if overflow {
          let neg = (lhs._nanoseconds < 0) != (rhs._nanoseconds < 0)
          return Stride(.nanoseconds(neg ? Int.min : Int.max))
        }
        return Stride(.nanoseconds(res))
      }

      public static func *= (lhs: inout Stride, rhs: Stride) {
        lhs = lhs * rhs
      }
    }
  }

  public static var main: DispatchQueue {
    return kido_dispatch_get_main_queue()
  }

  public class func global(qos: DispatchQoS.QoSClass = .default) -> DispatchQueue {
    return kido_dispatch_get_global_queue(Int(qos._rawQoS), 0)
  }

  public convenience init(
    label: String,
    qos: DispatchQoS = .unspecified,
    attributes: Attributes = [],
    autoreleaseFrequency: AutoreleaseFrequency = .inherit,
    target: DispatchQueue? = nil
  ) {
    self.init(
      __kidoLabel: label,
      qosClass: qos.qosClass._rawQoS,
      relativePriority: Int32(qos.relativePriority),
      concurrent: attributes.contains(.concurrent),
      initiallyInactive: attributes.contains(.initiallyInactive),
      autoreleaseFreq: autoreleaseFrequency._rawFreq,
      target: target
    )
  }

  public func async(
    group: DispatchGroup? = nil,
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    execute work: @escaping @convention(block) () -> Void
  ) {
    kido_dispatch_async(
      self,
      group,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      work
    )
  }

  public func async(execute workItem: DispatchWorkItem) {
    kido_dispatch_queue_async_block(self, workItem._block)
  }

  public func asyncAfter(
    deadline: DispatchTime,
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    execute work: @escaping @convention(block) () -> Void
  ) {
    kido_dispatch_async_after(
      self,
      deadline.rawValue,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      work
    )
  }

  public func asyncAfter(deadline: DispatchTime, execute workItem: DispatchWorkItem) {
    kido_dispatch_queue_after_block(self, deadline.rawValue, workItem._block)
  }

  public func sync<T>(execute work: () throws -> T) rethrows -> T {
    return try _syncHelper(
      fn: { block in
        withoutActuallyEscaping(block) { escapingBlock in
          var b = escapingBlock
          withUnsafeMutablePointer(to: &b) { ptr in
            kido_dispatch_sync_f(self, ptr) { raw in
              guard let rawPtr = raw else { return }
              rawPtr.assumingMemoryBound(to: (() -> Void).self).pointee()
            }
          }
        }
      },
      execute: work,
      rescue: { throw $0 }
    )
  }

  public func setSpecific<T>(key: DispatchSpecificKey<T>, value: T?) {
    let rawKey = Unmanaged.passUnretained(key).toOpaque()
    if let val = value {
      let box = Unmanaged.passRetained(_DispatchSpecificBox(val)).toOpaque()
      kido_dispatch_queue_set_specific(self, rawKey, box, _kidoSpecificDestructor)
    } else {
      kido_dispatch_queue_set_specific(self, rawKey, nil, nil)
    }
  }

  public class func getSpecific<T>(key: DispatchSpecificKey<T>) -> T? {
    let rawKey = Unmanaged.passUnretained(key).toOpaque()
    guard let raw = kido_dispatch_get_specific(rawKey) else {
      return nil
    }
    let box = Unmanaged<_DispatchSpecificBox>.fromOpaque(raw).takeUnretainedValue()
    return box.value as? T
  }
}

private func _syncHelper<T>(
  fn: (() -> Void) -> Void,
  execute work: () throws -> T,
  rescue: (Error) throws -> T
) rethrows -> T {
  var result: T?
  var thrown: Error?
  withoutActuallyEscaping(work) { escapingWork in
    fn {
      do {
        result = try escapingWork()
      } catch {
        thrown = error
      }
    }
  }
  if let e = thrown {
    return try rescue(e)
  }
  return result!
}

/* --- DispatchGroup / DispatchSemaphore --- */

extension DispatchGroup {
  public func wait() {
    _ = kido_dispatch_group_wait(self, kDispatchTimeForever)
  }

  public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
    return kido_dispatch_group_wait(self, timeout.rawValue) == 0 ? .success : .timedOut
  }

  public func notify(
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    queue: DispatchQueue,
    execute work: @escaping @convention(block) () -> Void
  ) {
    kido_dispatch_group_notify(
      self,
      queue,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      work
    )
  }
}

extension DispatchSemaphore {
  public func wait() {
    _ = kido_dispatch_semaphore_wait(self, kDispatchTimeForever)
  }

  public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
    return kido_dispatch_semaphore_wait(self, timeout.rawValue) == 0 ? .success : .timedOut
  }

  @discardableResult
  public func signal() -> Int {
    return kido_dispatch_semaphore_signal(self)
  }
}

/* --- DispatchSource --- */

extension DispatchSource {
  public struct TimerFlags: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let strict = TimerFlags(rawValue: 1)
  }

  public struct ProcessEvent: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let exit = ProcessEvent(rawValue: 0x80000000)
    public static let fork = ProcessEvent(rawValue: 0x40000000)
    public static let exec = ProcessEvent(rawValue: 0x20000000)
    public static let signal = ProcessEvent(rawValue: 0x08000000)
    public static let all: ProcessEvent = [.exit, .fork, .exec, .signal]
  }

  public struct FileSystemEvent: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let delete = FileSystemEvent(rawValue: 0x01)
    public static let write = FileSystemEvent(rawValue: 0x02)
    public static let extend = FileSystemEvent(rawValue: 0x04)
    public static let attrib = FileSystemEvent(rawValue: 0x08)
    public static let link = FileSystemEvent(rawValue: 0x10)
    public static let rename = FileSystemEvent(rawValue: 0x20)
    public static let revoke = FileSystemEvent(rawValue: 0x40)
    public static let funlock = FileSystemEvent(rawValue: 0x100)
    public static let all: FileSystemEvent = [.delete, .write, .extend, .attrib, .link, .rename, .revoke, .funlock]
  }

  public class func makeReadSource(
    fileDescriptor: Int32,
    queue: DispatchQueue? = nil
  ) -> DispatchSourceRead {
    return kido_dispatch_source_make_read(fileDescriptor, queue)
  }

  public class func makeWriteSource(
    fileDescriptor: Int32,
    queue: DispatchQueue? = nil
  ) -> DispatchSourceWrite {
    return kido_dispatch_source_make_write(fileDescriptor, queue)
  }

  public class func makeSignalSource(
    signal: Int32,
    queue: DispatchQueue? = nil
  ) -> DispatchSourceSignal {
    return kido_dispatch_source_make_signal(signal, queue)
  }

  public class func makeProcessSource(
    identifier: Int32,
    eventMask: ProcessEvent,
    queue: DispatchQueue? = nil
  ) -> DispatchSourceProcess {
    return kido_dispatch_source_make_proc(identifier, eventMask.rawValue, queue)
  }

  public class func makeFileSystemObjectSource(
    fileDescriptor: Int32,
    eventMask: FileSystemEvent,
    queue: DispatchQueue? = nil
  ) -> DispatchSourceFileSystemObject {
    return kido_dispatch_source_make_vnode(fileDescriptor, eventMask.rawValue, queue)
  }

  public class func makeTimerSource(
    flags: TimerFlags = [],
    queue: DispatchQueue? = nil
  ) -> DispatchSourceTimer {
    return kido_dispatch_source_make_timer(flags.rawValue, queue)
  }
}

extension DispatchSourceProtocol {
  public func setEventHandler(
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    handler: (@convention(block) () -> Void)?
  ) {
    kido_dispatch_source_set_event_handler(
      self,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      handler
    )
  }

  public func setCancelHandler(
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    handler: (@convention(block) () -> Void)?
  ) {
    kido_dispatch_source_set_cancel_handler(
      self,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      handler
    )
  }

  public func setRegistrationHandler(
    qos: DispatchQoS = .unspecified,
    flags: DispatchWorkItemFlags = [],
    handler: (@convention(block) () -> Void)?
  ) {
    kido_dispatch_source_set_registration_handler(
      self,
      qos.qosClass._rawQoS,
      Int32(qos.relativePriority),
      flags.rawValue,
      handler
    )
  }

  public func cancel() {
    kido_dispatch_source_cancel(self)
  }

  public var isCancelled: Bool {
    return kido_dispatch_source_testcancel(self) != 0
  }

  public func resume() {
    kido_dispatch_source_resume(self)
  }

  public func suspend() {
    kido_dispatch_source_suspend(self)
  }

  public func activate() {
    kido_dispatch_source_activate(self)
  }
}

extension DispatchSourceTimer {
  public func schedule(
    deadline: DispatchTime,
    repeating interval: DispatchTimeInterval = .never,
    leeway: DispatchTimeInterval = .nanoseconds(0)
  ) {
    let repNs: UInt64
    if let ns = interval._nanoseconds, ns > 0 {
      repNs = UInt64(ns)
    } else {
      repNs = kDispatchTimeForever
    }
    let leewayNs: UInt64 = UInt64(max(0, leeway._nanoseconds ?? 0))
    kido_dispatch_source_set_timer(self, deadline.rawValue, repNs, leewayNs)
  }

  public func schedule(
    deadline: DispatchTime,
    repeating interval: Double,
    leeway: DispatchTimeInterval = .nanoseconds(0)
  ) {
    let repNs: UInt64
    if interval > 0.0 && interval.isFinite {
      let scaled = interval * kNsPerSecDouble
      repNs = scaled >= Double(UInt64.max) ? kDispatchTimeForever : UInt64(scaled)
    } else {
      repNs = kDispatchTimeForever
    }
    let leewayNs: UInt64 = UInt64(max(0, leeway._nanoseconds ?? 0))
    kido_dispatch_source_set_timer(self, deadline.rawValue, repNs, leewayNs)
  }
}

/* --- Combine.Scheduler Conformance for DispatchQueue --- */

extension DispatchQueue: Combine.Scheduler {
  public var now: SchedulerTimeType {
    return SchedulerTimeType(.now())
  }

  public var minimumTolerance: SchedulerTimeType.Stride {
    return .nanoseconds(0)
  }

  public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
    self.async(
      group: options?.group,
      qos: options?.qos ?? .unspecified,
      flags: options?.flags ?? [],
      execute: action
    )
  }

  public func schedule(
    after date: SchedulerTimeType,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  ) {
    _ = tolerance
    self.asyncAfter(
      deadline: date.dispatchTime,
      qos: options?.qos ?? .unspecified,
      flags: options?.flags ?? [],
      execute: action
    )
  }

  public func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    let timer = DispatchSource.makeTimerSource(queue: self)
    /* Clamp non-positive intervals to 1 ms to prevent a 1 ns busy-spin timer storm. */
    let repNs = interval._nanoseconds > 0 ? interval._nanoseconds : 1_000_000
    let leewayNs = max(0, tolerance._nanoseconds)
    timer.schedule(
      deadline: date.dispatchTime,
      repeating: .nanoseconds(repNs),
      leeway: .nanoseconds(leewayNs)
    )
    timer.setEventHandler(
      qos: options?.qos ?? .unspecified,
      flags: options?.flags ?? [],
      handler: action
    )
    timer.resume()
    return AnyCancellable {
      timer.cancel()
    }
  }
}
