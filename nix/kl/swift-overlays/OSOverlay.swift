/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible os overlay
 * (os_log_type_t, OSLog, Logger, os_log, OSAllocatedUnfairLock).
 */

@_exported import os

public typealias OSLog = OS_os_log
public typealias OSLogType = os_log_type_t

extension os_log_type_t {
  public static var `default`: os_log_type_t { return os_log_type_t(rawValue: 0x00) }
  public static var info: os_log_type_t { return os_log_type_t(rawValue: 0x01) }
  public static var debug: os_log_type_t { return os_log_type_t(rawValue: 0x02) }
  public static var error: os_log_type_t { return os_log_type_t(rawValue: 0x10) }
  public static var fault: os_log_type_t { return os_log_type_t(rawValue: 0x11) }
}

extension OS_os_log {
  public static var `default`: OS_os_log {
    return kido_os_log_default()
  }

  public static var disabled: OS_os_log {
    return kido_os_log_disabled()
  }

  public static func create(subsystem: String, category: String) -> OS_os_log {
    return subsystem.withCString { sub in
      category.withCString { cat in
        return kido_os_log_create(sub, cat)
      }
    }
  }
}

public func os_log(
  _ type: os_log_type_t,
  dso: UnsafeRawPointer = #dsohandle,
  log: OS_os_log = .default,
  _ message: StaticString,
  _ args: CVarArg...
) {
  guard kido_os_log_is_enabled(log, type) else {
    return
  }
  let text: String
  if message.hasPointerRepresentation {
    text = String(cString: message.utf8Start)
  } else {
    text = String(message.unicodeScalar)
  }
  if args.isEmpty {
    text.withCString { cstr in
      kido_os_log_emit_str(dso, log, type, cstr)
    }
  } else {
    let rendered = _kidoFormatOSLog(text, args)
    rendered.withCString { cstr in
      kido_os_log_emit_str(dso, log, type, cstr)
    }
  }
}

private func _kidoFormatOSLog(_ format: String, _ args: [CVarArg]) -> String {
  var out = ""
  var argIdx = 0
  var it = format.makeIterator()
  while let ch = it.next() {
    if ch != "%" {
      out.append(ch)
      continue
    }
    guard let next = it.next() else {
      out.append("%")
      break
    }
    if next == "%" {
      out.append("%")
      continue
    }
    var spec = next
    /* Skip optional {public}/{private} annotations and width/length modifiers. */
    if spec == "{" {
      while let c = it.next(), c != "}" {}
      guard let after = it.next() else { break }
      spec = after
    }
    while spec == "-" || spec == "+" || spec == " " || spec == "#" || spec == "0" ||
          spec == "." || spec == "*" || (spec >= "0" && spec <= "9") ||
          spec == "l" || spec == "h" || spec == "z" || spec == "t" || spec == "q" {
      guard let after = it.next() else { break }
      spec = after
    }
    if argIdx < args.count {
      out.append(String(describing: args[argIdx]))
      argIdx += 1
    } else {
      out.append("%")
      out.append(spec)
    }
  }
  return out
}

public struct Logger: @unchecked Sendable {
  internal let _log: OS_os_log

  public init() {
    self._log = kido_os_log_default()
  }

  public init(_ log: OS_os_log) {
    self._log = log
  }

  public init(subsystem: String, category: String) {
    self._log = subsystem.withCString { sub in
      category.withCString { cat in
        return kido_os_log_create(sub, cat)
      }
    }
  }

  public var logObject: OS_os_log {
    return _log
  }

  public func log(level: os_log_type_t = .default, _ message: String) {
    message.withCString { cstr in
      kido_os_log_emit_str(#dsohandle, _log, level, cstr)
    }
  }

  public func debug(_ message: String) { log(level: .debug, message) }
  public func info(_ message: String) { log(level: .info, message) }
  public func notice(_ message: String) { log(level: .default, message) }
  public func warning(_ message: String) { log(level: .error, message) }
  public func error(_ message: String) { log(level: .error, message) }
  public func fault(_ message: String) { log(level: .fault, message) }
  public func critical(_ message: String) { log(level: .fault, message) }
}

@frozen
public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
  @usableFromInline
  internal let __lock: ManagedBuffer<State, UInt32>

  public init(uncheckedState initialState: State) {
    self.__lock = ManagedBuffer<State, UInt32>.create(minimumCapacity: 1) { buffer in
      buffer.withUnsafeMutablePointerToElements { lockPtr in
        lockPtr.initialize(to: 0)
      }
      return initialState
    }
  }

  public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
    return try self.__lock.withUnsafeMutablePointers { header, lockPtr in
      kido_unfair_lock_lock(UnsafeMutableRawPointer(lockPtr))
      defer { kido_unfair_lock_unlock(UnsafeMutableRawPointer(lockPtr)) }
      return try body(&header.pointee)
    }
  }

  public func withLock<R>(_ body: @Sendable (inout State) throws -> R) rethrows -> R where R: Sendable {
    return try self.withLockUnchecked(body)
  }

  public func withLockIfAvailableUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R? {
    return try self.__lock.withUnsafeMutablePointers { header, lockPtr in
      guard kido_unfair_lock_trylock(UnsafeMutableRawPointer(lockPtr)) else {
        return nil
      }
      defer { kido_unfair_lock_unlock(UnsafeMutableRawPointer(lockPtr)) }
      return try body(&header.pointee)
    }
  }

  public func withLockIfAvailable<R>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? where R: Sendable {
    return try self.withLockIfAvailableUnchecked(body)
  }
}

extension OSAllocatedUnfairLock where State: Sendable {
  public init(initialState: State) {
    self.init(uncheckedState: initialState)
  }
}

extension OSAllocatedUnfairLock where State == () {
  public init() {
    self.init(uncheckedState: ())
  }

  public func withLockUnchecked<R>(_ body: () throws -> R) rethrows -> R {
    return try withLockUnchecked { _ in try body() }
  }

  public func withLock<R>(_ body: @Sendable () throws -> R) rethrows -> R where R: Sendable {
    return try withLock { _ in try body() }
  }

  public func withLockIfAvailableUnchecked<R>(_ body: () throws -> R) rethrows -> R? {
    return try withLockIfAvailableUnchecked { _ in try body() }
  }

  public func withLockIfAvailable<R>(_ body: @Sendable () throws -> R) rethrows -> R? where R: Sendable {
    return try withLockIfAvailable { _ in try body() }
  }

  public func lock() {
    self.__lock.withUnsafeMutablePointerToElements { lockPtr in
      kido_unfair_lock_lock(UnsafeMutableRawPointer(lockPtr))
    }
  }

  public func unlock() {
    self.__lock.withUnsafeMutablePointerToElements { lockPtr in
      kido_unfair_lock_unlock(UnsafeMutableRawPointer(lockPtr))
    }
  }

  public func lockIfAvailable() -> Bool {
    return self.__lock.withUnsafeMutablePointerToElements { lockPtr in
      return kido_unfair_lock_trylock(UnsafeMutableRawPointer(lockPtr))
    }
  }
}
