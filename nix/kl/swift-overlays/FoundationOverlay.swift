/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5 ABI-compatible Foundation overlay value types (Date,
 * TimeZone, Notification) and Objective-C bridging conformances (String,
 * Array, Bool, numeric scalars, Dictionary, Set).
 */

@_exported import Foundation

private let kUTF8Encoding: UInt = 4 /* NSUTF8StringEncoding */

/* --- Foundation.Date (resilient) --- */

public struct Date: Equatable, Comparable, Hashable {
  internal var _time: Double

  public init() {
    self._time = NSDate.timeIntervalSinceReferenceDate()
  }

  public init(timeIntervalSinceReferenceDate ti: Double) {
    self._time = ti
  }

  public init(timeIntervalSince1970 ti: Double) {
    self._time = ti - 978307200.0
  }

  public var timeIntervalSinceReferenceDate: Double {
    return _time
  }

  public var timeIntervalSince1970: Double {
    return _time + 978307200.0
  }

  public static func == (lhs: Date, rhs: Date) -> Bool {
    return lhs._time == rhs._time
  }

  public static func < (lhs: Date, rhs: Date) -> Bool {
    return lhs._time < rhs._time
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_time)
  }
}

extension Date: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSDate

  public func _bridgeToObjectiveC() -> NSDate {
    return NSDate(timeIntervalSinceReferenceDate: _time)
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSDate, result: inout Date?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSDate,
    result: inout Date?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSDate?) -> Date {
    guard let ns = source else {
      return Date()
    }
    return Date(timeIntervalSinceReferenceDate: ns.timeIntervalSinceReferenceDate)
  }
}

/* --- Foundation.TimeZone (resilient) --- */

public struct TimeZone: Equatable, Hashable {
  internal var _wrapped: NSTimeZone

  internal init(_wrapped: NSTimeZone) {
    self._wrapped = _wrapped
  }

  public static var current: TimeZone {
    return TimeZone(_wrapped: NSTimeZone.system())
  }

  public static var autoupdatingCurrent: TimeZone {
    return TimeZone(_wrapped: NSTimeZone.local())
  }

  public static var knownTimeZoneIdentifiers: [String] {
    let nsNames = NSTimeZone.knownTimeZoneNames()
    return Array<String>._unconditionallyBridgeFromObjectiveC(nsNames)
  }

  public init?(identifier: __shared String) {
    let nsName = identifier._bridgeToObjectiveC()
    guard let tz = NSTimeZone(name: nsName) else {
      return nil
    }
    self._wrapped = tz
  }

  public init?(secondsFromGMT seconds: Int) {
    guard let tz = NSTimeZone(forSecondsFromGMT: seconds) else {
      return nil
    }
    self._wrapped = tz
  }

  public var identifier: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.name)
  }

  public func secondsFromGMT(for date: Date = Date()) -> Int {
    return _wrapped.secondsFromGMT(for: date._bridgeToObjectiveC())
  }

  public func abbreviation(for date: Date = Date()) -> String? {
    guard let abbr = _wrapped.abbreviation(for: date._bridgeToObjectiveC()) else {
      return nil
    }
    return String._unconditionallyBridgeFromObjectiveC(abbr)
  }

  public func isDaylightSavingTime(for date: Date = Date()) -> Bool {
    return _wrapped.isDaylightSavingTime(for: date._bridgeToObjectiveC())
  }

  public static func == (lhs: TimeZone, rhs: TimeZone) -> Bool {
    return lhs.identifier == rhs.identifier
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(identifier)
  }
}

extension TimeZone: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSTimeZone

  public func _bridgeToObjectiveC() -> NSTimeZone {
    return _wrapped
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSTimeZone, result: inout TimeZone?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSTimeZone,
    result: inout TimeZone?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSTimeZone?) -> TimeZone {
    guard let ns = source else {
      return TimeZone.current
    }
    return TimeZone(_wrapped: ns)
  }
}

/* --- Foundation.Locale (resilient) --- */

public struct Locale: Equatable, Hashable {
  internal var _wrapped: NSLocale

  internal init(_wrapped: NSLocale) {
    self._wrapped = _wrapped
  }

  public static var current: Locale {
    return Locale(_wrapped: NSLocale.current())
  }

  public init(identifier: String) {
    self._wrapped = NSLocale(localeIdentifier: identifier._bridgeToObjectiveC())
  }

  public var identifier: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.localeIdentifier)
  }

  public static func == (lhs: Locale, rhs: Locale) -> Bool {
    return lhs.identifier == rhs.identifier
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(identifier)
  }
}

extension Locale: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSLocale

  public func _bridgeToObjectiveC() -> NSLocale {
    return _wrapped
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSLocale, result: inout Locale?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSLocale,
    result: inout Locale?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSLocale?) -> Locale {
    guard let ns = source else {
      return Locale.current
    }
    return Locale(_wrapped: ns)
  }
}

/* --- Foundation.Notification (resilient) --- */

public struct Notification {
  public struct Name: RawRepresentable, Equatable, Hashable {
    public var rawValue: String

    public init(_ rawValue: String) {
      self.rawValue = rawValue
    }

    public init(rawValue: String) {
      self.rawValue = rawValue
    }
  }

  public var name: Notification.Name
  public var object: Any?
  public var userInfo: [AnyHashable: Any]?

  public init(name: Notification.Name, object: Any? = nil, userInfo: [AnyHashable: Any]? = nil) {
    self.name = name
    self.object = object
    self.userInfo = userInfo
  }
}

extension Notification: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNotification

  public func _bridgeToObjectiveC() -> NSNotification {
    let nsName = name.rawValue._bridgeToObjectiveC()
    let nsObj: Any? = object.map { _bridgeAnythingToObjectiveC($0) }
    let nsInfo: NSDictionary? = userInfo.map { $0._bridgeToObjectiveC() }
    return NSNotification(name: nsName, object: nsObj, userInfo: nsInfo)
  }

  public static func _forceBridgeFromObjectiveC(
    _ source: NSNotification,
    result: inout Notification?
  ) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNotification,
    result: inout Notification?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(
    _ source: NSNotification?
  ) -> Notification {
    guard let ns = source else {
      return Notification(name: Notification.Name(""))
    }
    let bridgedName = String._unconditionallyBridgeFromObjectiveC(ns.name)
    let bridgedInfo: [AnyHashable: Any]? = ns.userInfo.map {
      Dictionary<AnyHashable, Any>._unconditionallyBridgeFromObjectiveC($0)
    }
    return Notification(name: Notification.Name(bridgedName), object: ns.object, userInfo: bridgedInfo)
  }
}

/* --- String <-> NSString bridging --- */

extension String: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSString

  public func _bridgeToObjectiveC() -> NSString {
    var copy = self
    return copy.withUTF8 { buf in
      if buf.count == 0 {
        return NSString(utf8String: "")!
      }
      if let base = buf.baseAddress,
         let str = NSString(bytes: base, length: buf.count, encoding: kUTF8Encoding) {
        return str
      }
      return NSString(utf8String: "")!
    }
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSString, result: inout String?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSString,
    result: inout String?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSString?) -> String {
    guard let ns = source else {
      return ""
    }
    if let utf8Data = ns.data(usingEncoding: kUTF8Encoding) {
      let len = utf8Data.length
      if len == 0 {
        return ""
      }
      if let decoded: String = withExtendedLifetime(utf8Data, {
        guard let ptr = utf8Data.bytes else {
          return nil
        }
        let buf = UnsafeBufferPointer<UInt8>(
          start: ptr.assumingMemoryBound(to: UInt8.self),
          count: len
        )
        return String(decoding: buf, as: UTF8.self)
      }) {
        return decoded
      }
    }
    return withExtendedLifetime(ns) {
      if let cstr = ns.utf8String {
        return String(cString: cstr)
      }
      return ""
    }
  }
}

/* --- Array <-> NSArray bridging --- */

extension Array: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSArray

  public func _bridgeToObjectiveC() -> NSArray {
    let mutable = NSMutableArray(capacity: self.count)
    for element in self {
      mutable.add(_bridgeAnythingToObjectiveC(element))
    }
    return mutable
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSArray, result: inout [Element]?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSArray,
    result: inout [Element]?
  ) -> Bool {
    let count = source.count
    var out: [Element] = []
    out.reserveCapacity(count)
    for i in 0..<count {
      let obj = source.object(at: i)
      guard let elem = obj as? Element else {
        result = nil
        return false
      }
      out.append(elem)
    }
    result = out
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSArray?) -> [Element] {
    guard let ns = source else {
      return []
    }
    let count = ns.count
    var out: [Element] = []
    out.reserveCapacity(count)
    for i in 0..<count {
      let obj = ns.object(at: i)
      if let elem = obj as? Element {
        out.append(elem)
      }
    }
    return out
  }
}

/* --- Dictionary <-> NSDictionary bridging --- */

extension Dictionary: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSDictionary

  public func _bridgeToObjectiveC() -> NSDictionary {
    let mutable = NSMutableDictionary(capacity: self.count)
    for (k, v) in self {
      mutable.setObject(_bridgeAnythingToObjectiveC(v), forKey: _bridgeAnythingToObjectiveC(k))
    }
    return mutable
  }

  public static func _forceBridgeFromObjectiveC(
    _ source: NSDictionary,
    result: inout [Key: Value]?
  ) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSDictionary,
    result: inout [Key: Value]?
  ) -> Bool {
    let keys = source.allKeys
    let count = keys.count
    var out: [Key: Value] = Dictionary(minimumCapacity: count)
    for i in 0..<count {
      let rawKey = keys.object(at: i)
      guard let rawVal = source.object(forKey: rawKey),
            let k = rawKey as? Key,
            let v = rawVal as? Value else {
        result = nil
        return false
      }
      out[k] = v
    }
    result = out
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(
    _ source: NSDictionary?
  ) -> [Key: Value] {
    guard let ns = source else {
      return [:]
    }
    let keys = ns.allKeys
    let count = keys.count
    var out: [Key: Value] = Dictionary(minimumCapacity: count)
    for i in 0..<count {
      let rawKey = keys.object(at: i)
      if let rawVal = ns.object(forKey: rawKey),
         let k = rawKey as? Key,
         let v = rawVal as? Value {
        out[k] = v
      }
    }
    return out
  }
}

/* --- Set <-> NSSet bridging --- */

extension Set: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSSet

  public func _bridgeToObjectiveC() -> NSSet {
    let mutable = NSMutableSet(capacity: self.count)
    for elem in self {
      mutable.add(_bridgeAnythingToObjectiveC(elem))
    }
    return mutable
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSSet, result: inout Set<Element>?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSSet,
    result: inout Set<Element>?
  ) -> Bool {
    let objs = source.allObjects
    let count = objs.count
    var out: Set<Element> = Set(minimumCapacity: count)
    for i in 0..<count {
      let raw = objs.object(at: i)
      guard let elem = raw as? Element else {
        result = nil
        return false
      }
      out.insert(elem)
    }
    result = out
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSSet?) -> Set<Element> {
    guard let ns = source else {
      return []
    }
    let objs = ns.allObjects
    let count = objs.count
    var out: Set<Element> = Set(minimumCapacity: count)
    for i in 0..<count {
      let raw = objs.object(at: i)
      if let elem = raw as? Element {
        out.insert(elem)
      }
    }
    return out
  }
}

/* --- Bool / Numeric scalar <-> NSNumber bridging --- */

extension Bool: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNumber

  public func _bridgeToObjectiveC() -> NSNumber {
    return NSNumber(bool: self)
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSNumber, result: inout Bool?) {
    result = source.boolValue
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNumber,
    result: inout Bool?
  ) -> Bool {
    result = source.boolValue
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNumber?) -> Bool {
    return source?.boolValue ?? false
  }
}

extension Int: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNumber

  public func _bridgeToObjectiveC() -> NSNumber {
    return NSNumber(longLong: Int64(self))
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSNumber, result: inout Int?) {
    result = Int(source.longLongValue)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNumber,
    result: inout Int?
  ) -> Bool {
    result = Int(source.longLongValue)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNumber?) -> Int {
    return source.map { Int($0.longLongValue) } ?? 0
  }
}

extension UInt: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNumber

  public func _bridgeToObjectiveC() -> NSNumber {
    return NSNumber(unsignedLongLong: UInt64(self))
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSNumber, result: inout UInt?) {
    result = UInt(source.unsignedLongLongValue)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNumber,
    result: inout UInt?
  ) -> Bool {
    result = UInt(source.unsignedLongLongValue)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNumber?) -> UInt {
    return source.map { UInt($0.unsignedLongLongValue) } ?? 0
  }
}

extension Float: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNumber

  public func _bridgeToObjectiveC() -> NSNumber {
    return NSNumber(float: self)
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSNumber, result: inout Float?) {
    result = source.floatValue
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNumber,
    result: inout Float?
  ) -> Bool {
    result = source.floatValue
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNumber?) -> Float {
    return source?.floatValue ?? 0.0
  }
}

extension Double: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSNumber

  public func _bridgeToObjectiveC() -> NSNumber {
    return NSNumber(double: self)
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSNumber, result: inout Double?) {
    result = source.doubleValue
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSNumber,
    result: inout Double?
  ) -> Bool {
    result = source.doubleValue
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNumber?) -> Double {
    return source?.doubleValue ?? 0.0
  }
}

extension NSNumber {
  public convenience init(booleanLiteral value: Bool) {
    self.init(bool: value)
  }

  public convenience init(integerLiteral value: Int) {
    self.init(longLong: Int64(value))
  }

  public convenience init(floatLiteral value: Double) {
    self.init(double: value)
  }
}
