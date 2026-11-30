/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift 5/6 ABI-compatible Foundation overlay value types
 * (Date, TimeZone, Locale, Notification, URL, URLComponents, URLQueryItem,
 *  URLResourceValues, URLRequest, UUID, CharacterSet, Calendar, IndexSet,
 *  LocalizedError, CocoaError, URLError, NSKeyValueObservation, String/FileHandle/
 *  NSEnumerator extensions) and Objective-C bridging conformances.
 */

@_exported import Foundation
import Combine

private let kUTF8Encoding: UInt = 4 /* NSUTF8StringEncoding */
private let kReferenceDateTo1970: Double = 978307200.0

public let NSNotFound: Int = Int.max

/* --- LocalizedError / _ErrorCodeProtocol / _BridgedStoredNSError / CocoaError / URLError --- */

public protocol LocalizedError: Error {
  var errorDescription: String? { get }
  var failureReason: String? { get }
  var recoverySuggestion: String? { get }
  var helpAnchor: String? { get }
}

extension LocalizedError {
  public var errorDescription: String? { return nil }
  public var failureReason: String? { return nil }
  public var recoverySuggestion: String? { return nil }
  public var helpAnchor: String? { return nil }
}

public protocol _ErrorCodeProtocol: Equatable, RawRepresentable {
  associatedtype _ErrorType: _BridgedStoredNSError where _ErrorType.Code == Self
}

extension _ErrorCodeProtocol {
  public static func ~= (match: Self, error: Error) -> Bool {
    guard let bridged = error as? Self._ErrorType else {
      return false
    }
    return bridged.code == match
  }
}

public protocol _BridgedStoredNSError: Error, Hashable {
  associatedtype Code: RawRepresentable, Equatable where Code.RawValue == Int
  static var _nsErrorDomain: String { get }
  var _nsError: NSError { get }
  init(_nsError error: NSError)
}

extension _BridgedStoredNSError {
  public var code: Code {
    return Code(rawValue: _nsError.code)!
  }

  public var hashValue: Int {
    return _nsError.hash.hashValue
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_nsError.code)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    return lhs._nsError.isEqual(rhs._nsError)
  }
}

public struct CocoaError: _BridgedStoredNSError {
  public struct Code: RawRepresentable, Equatable, Hashable, _ErrorCodeProtocol {
    public typealias _ErrorType = CocoaError
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static var fileNoSuchFile: Code { return Code(rawValue: 4) }
    public static var fileReadUnknown: Code { return Code(rawValue: 256) }
    public static var fileReadNoSuchFile: Code { return Code(rawValue: 260) }
    public static var fileWriteUnknown: Code { return Code(rawValue: 512) }
    public static var userCancelled: Code { return Code(rawValue: 3072) }
  }

  public static var _nsErrorDomain: String { return "NSCocoaErrorDomain" }
  public let _nsError: NSError

  public init(_nsError error: NSError) {
    self._nsError = error
  }

  public init(_ code: Code, userInfo: [String: Any] = [:]) {
    let nsInfo = userInfo.isEmpty ? nil : userInfo._bridgeToObjectiveC()
    self._nsError = NSError(
      domain: CocoaError._nsErrorDomain._bridgeToObjectiveC(),
      code: code.rawValue,
      userInfo: nsInfo
    )
  }

  public static var fileNoSuchFile: Code { return .fileNoSuchFile }
}

public struct URLError: _BridgedStoredNSError {
  public struct Code: RawRepresentable, Equatable, Hashable, _ErrorCodeProtocol {
    public typealias _ErrorType = URLError
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static var unknown: Code { return Code(rawValue: -1) }
    public static var cancelled: Code { return Code(rawValue: -999) }
    public static var badURL: Code { return Code(rawValue: -1000) }
    public static var timedOut: Code { return Code(rawValue: -1001) }
    public static var cannotConnectToHost: Code { return Code(rawValue: -1004) }
  }

  public static var _nsErrorDomain: String { return "NSURLErrorDomain" }
  public let _nsError: NSError

  public init(_nsError error: NSError) {
    self._nsError = error
  }

  public init(_ code: Code, userInfo: [String: Any] = [:]) {
    let nsInfo = userInfo.isEmpty ? nil : userInfo._bridgeToObjectiveC()
    self._nsError = NSError(
      domain: URLError._nsErrorDomain._bridgeToObjectiveC(),
      code: code.rawValue,
      userInfo: nsInfo
    )
  }
}

extension NSError: Error {}
extension CFError: Error {}

private func _extractExistingNSError<E: Error>(_ err: E) -> NSError? {
  if E.self is NSError.Type {
    return (err as AnyObject) as? NSError
  }
  return nil
}

public func _convertNSErrorToError(_ error: NSError?) -> Error {
  guard let nsErr = error else {
    return NSError(domain: "Foundation.GenericError"._bridgeToObjectiveC(), code: -1, userInfo: nil)
  }
  let dom = String._unconditionallyBridgeFromObjectiveC(nsErr.domain)
  if dom == URLError._nsErrorDomain {
    return URLError(_nsError: nsErr)
  }
  if dom == CocoaError._nsErrorDomain {
    return CocoaError(_nsError: nsErr)
  }
  return nsErr
}

public func _convertErrorToNSError(_ error: Error) -> NSError {
  if let existing = _extractExistingNSError(error) {
    return existing
  }
  if let ce = error as? CocoaError {
    return ce._nsError
  }
  if let ue = error as? URLError {
    return ue._nsError
  }
  let desc: String
  if let le = error as? LocalizedError, let d = le.errorDescription {
    desc = d
  } else {
    desc = String(describing: error)
  }
  let info = NSMutableDictionary(capacity: 1)
  info.setObject(desc._bridgeToObjectiveC(), forKey: "NSLocalizedDescription"._bridgeToObjectiveC())
  return NSError(domain: "Swift.Error"._bridgeToObjectiveC(), code: 1, userInfo: info)
}

extension Error {
  public var localizedDescription: String {
    if let le = self as? LocalizedError, let d = le.errorDescription {
      return d
    }
    if let existing = _extractExistingNSError(self) {
      return String._unconditionallyBridgeFromObjectiveC(existing.localizedDescription)
    }
    if let ce = self as? CocoaError {
      return String._unconditionallyBridgeFromObjectiveC(ce._nsError.localizedDescription)
    }
    if let ue = self as? URLError {
      return String._unconditionallyBridgeFromObjectiveC(ue._nsError.localizedDescription)
    }
    return String(describing: self)
  }
}

/* --- Foundation.Date (resilient) --- */

public struct Date: Equatable, Comparable, Hashable, Codable {
  internal var _time: Double

  public static var timeIntervalSinceReferenceDate: Double {
    return NSDate.timeIntervalSinceReferenceDate()
  }

  public static let distantPast = Date(timeIntervalSinceReferenceDate: -63114076800.0)
  public static let distantFuture = Date(timeIntervalSinceReferenceDate: 63113904000.0)

  public init() {
    self._time = NSDate.timeIntervalSinceReferenceDate()
  }

  public init(timeIntervalSinceReferenceDate ti: Double) {
    self._time = ti
  }

  public init(timeIntervalSince1970 ti: Double) {
    self._time = ti - kReferenceDateTo1970
  }

  public init(timeIntervalSinceNow ti: Double) {
    self._time = NSDate.timeIntervalSinceReferenceDate() + ti
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    self._time = try c.decode(Double.self)
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(_time)
  }

  public var timeIntervalSinceReferenceDate: Double {
    return _time
  }

  public var timeIntervalSince1970: Double {
    return _time + kReferenceDateTo1970
  }

  public var timeIntervalSinceNow: Double {
    return _time - NSDate.timeIntervalSinceReferenceDate()
  }

  public func timeIntervalSince(_ date: Date) -> Double {
    return _time - date._time
  }

  public func addingTimeInterval(_ timeInterval: Double) -> Date {
    return Date(timeIntervalSinceReferenceDate: _time + timeInterval)
  }

  public static func == (lhs: Date, rhs: Date) -> Bool {
    return lhs._time == rhs._time
  }

  public static func < (lhs: Date, rhs: Date) -> Bool {
    return lhs._time < rhs._time
  }

  public static func > (lhs: Date, rhs: Date) -> Bool {
    return lhs._time > rhs._time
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

/* --- Foundation.URL / URLResourceValues / URLQueryItem / URLComponents / URLRequest --- */

extension NSURLResourceKey: Hashable {
  public static func == (lhs: NSURLResourceKey, rhs: NSURLResourceKey) -> Bool {
    return lhs.rawValue.isEqual(rhs.rawValue)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(rawValue.hash)
  }
}

public struct URLResourceValues {
  public var allValues: [NSURLResourceKey: Any]
  public var fileSize: Int?
  public var contentModificationDate: Date?
  internal var _pathExtension: String?

  public init() {
    self.allValues = [:]
    self.fileSize = nil
    self.contentModificationDate = nil
    self._pathExtension = nil
  }

  internal init(fileSize: Int?, contentModificationDate: Date?, pathExtension: String?) {
    self.allValues = [:]
    self.fileSize = fileSize
    self.contentModificationDate = contentModificationDate
    self._pathExtension = pathExtension
  }

  public var _kidoPathExtension: String? {
    return _pathExtension
  }
}

public struct URL: Equatable, Hashable, Codable {
  internal var _wrapped: NSURL

  internal init(_wrapped: NSURL) {
    self._wrapped = _wrapped
  }

  public init?(string: __shared String) {
    guard let u = NSURL(string: string._bridgeToObjectiveC()) else {
      return nil
    }
    self._wrapped = u
  }

  public init?(string: __shared String, relativeTo url: __shared URL?) {
    guard let u = NSURL(string: string._bridgeToObjectiveC(), relativeTo: url?._wrapped) else {
      return nil
    }
    self._wrapped = u
  }

  public init(fileURLWithPath path: __shared String) {
    self._wrapped = NSURL(fileURLWithPath: path._bridgeToObjectiveC())
  }

  public init(fileURLWithPath path: __shared String, isDirectory: Bool) {
    self._wrapped = NSURL(fileURLWithPath: path._bridgeToObjectiveC(), isDirectory: isDirectory)
  }

  public init?(dataRepresentation data: __shared Data, relativeTo url: __shared URL?, isAbsolute: Bool = false) {
    guard let s = String(data: data, encoding: .utf8) else {
      return nil
    }
    if let base = url, !isAbsolute {
      guard let u = NSURL(string: s._bridgeToObjectiveC(), relativeTo: base._wrapped) else {
        return nil
      }
      self._wrapped = u
    } else {
      guard let u = NSURL(string: s._bridgeToObjectiveC()) else {
        return nil
      }
      self._wrapped = u
    }
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let str = try container.decode(String.self)
    guard let u = URL(string: str) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid URL: \(str)"))
    }
    self = u
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(absoluteString)
  }

  public var absoluteString: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.absoluteString)
  }

  public var path: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.path)
  }

  public var scheme: String? {
    return _wrapped.scheme.map { String._unconditionallyBridgeFromObjectiveC($0) }
  }

  public var host: String? {
    return _wrapped.host.map { String._unconditionallyBridgeFromObjectiveC($0) }
  }

  public var lastPathComponent: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.lastPathComponent)
  }

  public var pathExtension: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.pathExtension)
  }

  public var isFileURL: Bool {
    return _wrapped.isFileURL
  }

  public var standardizedFileURL: URL {
    if let std = _wrapped.standardized {
      return URL(_wrapped: std)
    }
    return self
  }

  public func appendingPathComponent(_ pathComponent: String) -> URL {
    if let next = _wrapped.appendingPathComponent(pathComponent._bridgeToObjectiveC()) {
      return URL(_wrapped: next)
    }
    return self
  }

  public func appendingPathComponent(_ pathComponent: String, isDirectory: Bool) -> URL {
    if let next = _wrapped.appendingPathComponent(pathComponent._bridgeToObjectiveC(), isDirectory: isDirectory) {
      return URL(_wrapped: next)
    }
    return self
  }

  public func appendingPathExtension(_ pathExtension: String) -> URL {
    if let next = _wrapped.appendingPathExtension(pathExtension._bridgeToObjectiveC()) {
      return URL(_wrapped: next)
    }
    return self
  }

  public func deletingLastPathComponent() -> URL {
    if let next = _wrapped.deletingLastPathComponent() {
      return URL(_wrapped: next)
    }
    return self
  }

  public func resolvingSymlinksInPath() -> URL {
    if !isFileURL {
      return self
    }
    return standardizedFileURL
  }

  public func startAccessingSecurityScopedResource() -> Bool {
    return true
  }

  public func stopAccessingSecurityScopedResource() {}

  public func resourceValues(forKeys keys: Set<NSURLResourceKey>) throws -> URLResourceValues {
    _ = keys
    let fm = NSFileManager.default()
    var nsErr: NSError?
    guard let attrs = fm.attributesOfItem(atPath: path._bridgeToObjectiveC(), error: &nsErr) else {
      if let err = nsErr {
        throw _convertNSErrorToError(err)
      }
      throw CocoaError(.fileReadNoSuchFile)
    }
    let sizeObj = attrs.object(forKey: "NSFileSize"._bridgeToObjectiveC()) as? NSNumber
    let modObj = attrs.object(forKey: "NSFileModificationDate"._bridgeToObjectiveC()) as? NSDate
    let fileSize = sizeObj.map { Int($0.longLongValue) }
    let modDate = modObj.map { Date._unconditionallyBridgeFromObjectiveC($0) }
    let ext = pathExtension
    return URLResourceValues(
      fileSize: fileSize,
      contentModificationDate: modDate,
      pathExtension: ext.isEmpty ? nil : ext
    )
  }

  public static func == (lhs: URL, rhs: URL) -> Bool {
    return lhs.absoluteString == rhs.absoluteString
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(absoluteString)
  }
}

extension URL: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSURL

  public func _bridgeToObjectiveC() -> NSURL {
    return _wrapped
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSURL, result: inout URL?) {
    result = URL(_wrapped: source)
  }

  public static func _conditionallyBridgeFromObjectiveC(_ source: NSURL, result: inout URL?) -> Bool {
    result = URL(_wrapped: source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURL?) -> URL {
    guard let u = source else {
      return URL(fileURLWithPath: "/")
    }
    return URL(_wrapped: u)
  }
}

public struct URLQueryItem: Equatable, Hashable {
  public var name: String
  public var value: String?

  public init(name: __shared String, value: __shared String?) {
    self.name = name
    self.value = value
  }
}

extension URLQueryItem: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSURLQueryItem

  public func _bridgeToObjectiveC() -> NSURLQueryItem {
    return NSURLQueryItem(name: name._bridgeToObjectiveC(), value: value?._bridgeToObjectiveC())
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSURLQueryItem, result: inout URLQueryItem?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }

  public static func _conditionallyBridgeFromObjectiveC(
    _ source: NSURLQueryItem,
    result: inout URLQueryItem?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURLQueryItem?) -> URLQueryItem {
    guard let q = source else {
      return URLQueryItem(name: "", value: nil)
    }
    return URLQueryItem(
      name: String._unconditionallyBridgeFromObjectiveC(q.name),
      value: q.value.map { String._unconditionallyBridgeFromObjectiveC($0) }
    )
  }
}

private final class _URLComponentsBox {
  var obj: NSURLComponents
  init(_ obj: NSURLComponents) { self.obj = obj }
}

public struct URLComponents: Equatable, Hashable {
  private var _box: _URLComponentsBox

  private var _wrapped: NSURLComponents { return _box.obj }

  private mutating func _ensureUnique() -> NSURLComponents {
    if !isKnownUniquelyReferenced(&_box) {
      _box = _URLComponentsBox(_box.obj.copy())
    }
    return _box.obj
  }

  public init() {
    self._box = _URLComponentsBox(NSURLComponents())
  }

  public init?(string: __shared String) {
    guard let c = NSURLComponents(string: string._bridgeToObjectiveC()) else {
      return nil
    }
    self._box = _URLComponentsBox(c)
  }

  public init?(url: __shared URL, resolvingAgainstBaseURL resolve: Bool) {
    guard let c = NSURLComponents(url: url._wrapped, resolvingAgainstBaseURL: resolve) else {
      return nil
    }
    self._box = _URLComponentsBox(c)
  }

  public var url: URL? {
    return _wrapped.url.map { URL(_wrapped: $0) }
  }

  public var scheme: String? {
    get { return _wrapped.scheme.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().scheme = newValue?._bridgeToObjectiveC() }
  }

  public var user: String? {
    get { return _wrapped.user.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().user = newValue?._bridgeToObjectiveC() }
  }

  public var password: String? {
    get { return _wrapped.password.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().password = newValue?._bridgeToObjectiveC() }
  }

  public var host: String? {
    get { return _wrapped.host.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().host = newValue?._bridgeToObjectiveC() }
  }

  public var port: Int? {
    get { return _wrapped.port.map { Int($0.longLongValue) } }
    set { _ensureUnique().port = newValue.map { NSNumber(longLong: Int64($0)) } }
  }

  public var path: String {
    get { return String._unconditionallyBridgeFromObjectiveC(_wrapped.path) }
    set { _ensureUnique().path = newValue._bridgeToObjectiveC() }
  }

  public var query: String? {
    get { return _wrapped.query.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().query = newValue?._bridgeToObjectiveC() }
  }

  public var fragment: String? {
    get { return _wrapped.fragment.map { String._unconditionallyBridgeFromObjectiveC($0) } }
    set { _ensureUnique().fragment = newValue?._bridgeToObjectiveC() }
  }

  public var queryItems: [URLQueryItem]? {
    get {
      guard let arr = _wrapped.queryItems else { return nil }
      var out: [URLQueryItem] = []
      let n = arr.count
      out.reserveCapacity(n)
      for i in 0..<n {
        if let q = arr.object(at: i) as? NSURLQueryItem {
          out.append(URLQueryItem._unconditionallyBridgeFromObjectiveC(q))
        }
      }
      return out
    }
    set {
      if let items = newValue {
        let mut = NSMutableArray(capacity: items.count)
        for item in items {
          mut.add(item._bridgeToObjectiveC())
        }
        _ensureUnique().queryItems = mut
      } else {
        _ensureUnique().queryItems = nil
      }
    }
  }

  public static func == (lhs: URLComponents, rhs: URLComponents) -> Bool {
    return lhs.url == rhs.url
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(url)
  }
}

private final class _URLRequestBox {
  var obj: NSMutableURLRequest
  init(_ obj: NSMutableURLRequest) { self.obj = obj }
}

public struct URLRequest {
  private var _box: _URLRequestBox

  private mutating func _ensureUnique() -> NSMutableURLRequest {
    if !isKnownUniquelyReferenced(&_box) {
      let copied = _box.obj.mutableCopy() as! NSMutableURLRequest
      _box = _URLRequestBox(copied)
    }
    return _box.obj
  }

  public init(
    url: URL,
    cachePolicy: NSURLRequestCachePolicy = .useProtocolCachePolicy,
    timeoutInterval: Double = 60.0
  ) {
    self._box = _URLRequestBox(
      NSMutableURLRequest(
        url: url._wrapped,
        cachePolicy: cachePolicy,
        timeoutInterval: timeoutInterval
      )
    )
  }

  public var url: URL? {
    return _box.obj.url.map { URL(_wrapped: $0) }
  }

  public func value(forHTTPHeaderField field: String) -> String? {
    return _box.obj.value(forHTTPHeaderField: field._bridgeToObjectiveC()).map {
      String._unconditionallyBridgeFromObjectiveC($0)
    }
  }

  public mutating func setValue(_ value: String?, forHTTPHeaderField field: String) {
    _ensureUnique().setValue(value?._bridgeToObjectiveC(), forHTTPHeaderField: field._bridgeToObjectiveC())
  }

  public func _bridgeToObjectiveC() -> NSURLRequest {
    return _box.obj.copy()
  }
}

/* --- Foundation.UUID (resilient) --- */

public struct UUID: Equatable, Hashable, CustomStringConvertible, Codable {
  internal var _wrapped: NSUUID

  public init() {
    self._wrapped = NSUUID()
  }

  public init?(uuidString string: __shared String) {
    guard let u = NSUUID(uuidString: string._bridgeToObjectiveC()) else {
      return nil
    }
    self._wrapped = u
  }

  internal init(_wrapped: NSUUID) {
    self._wrapped = _wrapped
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    let s = try c.decode(String.self)
    guard let u = UUID(uuidString: s) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid UUID: \(s)"))
    }
    self = u
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(uuidString)
  }

  public var uuidString: String {
    return String._unconditionallyBridgeFromObjectiveC(_wrapped.uuidString)
  }

  public var description: String {
    return uuidString
  }

  public static func == (lhs: UUID, rhs: UUID) -> Bool {
    return lhs.uuidString == rhs.uuidString
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(uuidString)
  }
}

extension UUID: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSUUID

  public func _bridgeToObjectiveC() -> NSUUID {
    return _wrapped
  }

  public static func _forceBridgeFromObjectiveC(_ source: NSUUID, result: inout UUID?) {
    result = UUID(_wrapped: source)
  }

  public static func _conditionallyBridgeFromObjectiveC(_ source: NSUUID, result: inout UUID?) -> Bool {
    result = UUID(_wrapped: source)
    return true
  }

  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSUUID?) -> UUID {
    guard let u = source else { return UUID() }
    return UUID(_wrapped: u)
  }
}

/* --- Foundation.CharacterSet (resilient) --- */

public struct CharacterSet: Equatable, Hashable {
  internal var _wrapped: NSCharacterSet

  internal init(_wrapped: NSCharacterSet) {
    self._wrapped = _wrapped
  }

  public static var whitespaces: CharacterSet {
    return CharacterSet(_wrapped: NSCharacterSet.whitespaces())
  }

  public static var whitespacesAndNewlines: CharacterSet {
    return CharacterSet(_wrapped: NSCharacterSet.whitespacesAndNewlines())
  }

  public static var alphanumerics: CharacterSet {
    return CharacterSet(_wrapped: NSCharacterSet.alphanumerics())
  }

  public static var controlCharacters: CharacterSet {
    return CharacterSet(_wrapped: NSCharacterSet.controlCharacters())
  }

  public init(charactersIn string: __shared String) {
    self._wrapped = NSCharacterSet(charactersIn: string._bridgeToObjectiveC())
  }

  public func contains(_ member: Unicode.Scalar) -> Bool {
    return _wrapped.longCharacterIsMember(member.value)
  }

  public static func == (lhs: CharacterSet, rhs: CharacterSet) -> Bool {
    return lhs._wrapped.isEqual(rhs._wrapped)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_wrapped.hash)
  }
}

/* --- Foundation.Calendar / IndexSet --- */

public struct Calendar: Equatable, Hashable {
  public enum Identifier {
    case gregorian
    case buddhist
    case chinese
    case coptic
    case ethiopicAmeteMihret
    case ethiopicAmeteAlem
    case hebrew
    case iso8601
    case indian
    case islamic
    case islamicCivil
    case japanese
    case persian
    case republicOfChina
    case islamicTabular
    case islamicUmmAlQura

    internal var _nsIdentifier: String {
      switch self {
      case .gregorian: return "gregorian"
      case .iso8601: return "iso8601"
      case .japanese: return "japanese"
      case .buddhist: return "buddhist"
      case .chinese: return "chinese"
      default: return "gregorian"
      }
    }
  }

  internal var _wrapped: NSCalendar

  public init(identifier: __shared Identifier) {
    self._wrapped = NSCalendar(calendarIdentifier: identifier._nsIdentifier._bridgeToObjectiveC()) ?? NSCalendar.current()
  }

  internal init(_wrapped: NSCalendar) {
    self._wrapped = _wrapped
  }

  public func _bridgeToObjectiveC() -> NSCalendar {
    return _wrapped
  }

  public static func == (lhs: Calendar, rhs: Calendar) -> Bool {
    return lhs._wrapped.isEqual(rhs._wrapped)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_wrapped.hash)
  }
}

public struct IndexSet: Equatable, Hashable {
  internal var _wrapped: NSIndexSet

  public init() {
    self._wrapped = NSIndexSet()
  }

  public init(integer: Int) {
    self._wrapped = NSIndexSet(index: Swift.max(0, integer))
  }

  public var count: Int {
    return Int(_wrapped.count)
  }

  public func contains(_ integer: Int) -> Bool {
    guard integer >= 0 else { return false }
    return _wrapped.contains(integer)
  }

  public static func == (lhs: IndexSet, rhs: IndexSet) -> Bool {
    return lhs._wrapped.isEqual(rhs._wrapped)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(_wrapped.hash)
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

  public static var autoupdatingCurrent: Locale {
    return Locale(_wrapped: NSLocale.autoupdatingCurrent())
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

/* --- NSKeyValueObservation / _KeyValueCodingAndObserving --- */

public struct NSKeyValueObservedChange<Value> {
  public let oldValue: Value?
  public let newValue: Value?
  public let isPrior: Bool

  public init(oldValue: Value? = nil, newValue: Value? = nil, isPrior: Bool = false) {
    self.oldValue = oldValue
    self.newValue = newValue
    self.isPrior = isPrior
  }
}

/* Separate KVO observer proxy so NSKeyValueObservation.deinit can never be
 * resurrected by a concurrent KVO notification, and all state transitions are
 * serialized under a pthread mutex unlocked prior to invoking callbacks or
 * removeObserver: (preventing re-entrant deadlocks). */
internal final class _KidoKVOProxy: NSObject {
  private let _mutex: UnsafeMutableRawPointer
  private weak var _object: NSObject?
  private let _path: String
  private var _callback: ((NSObject, NSDictionary?) -> Void)?
  private var _active: Bool = false

  internal init(object: NSObject, keyPath: String, callback: @escaping (NSObject, NSDictionary?) -> Void) {
    self._mutex = kido_fnd_mutex_create()
    self._object = object
    self._path = keyPath
    self._callback = callback
    super.init()
  }

  internal func start(options: NSKeyValueObservingOptions) {
    kido_fnd_mutex_lock(_mutex)
    guard !_active, let obj = _object else {
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    _active = true
    let pathNS = _path._bridgeToObjectiveC()
    kido_fnd_mutex_unlock(_mutex)
    obj.addObserver(self, forKeyPath: pathNS, options: options, context: nil)
  }

  @objc
  internal override func observeValue(
    forKeyPath keyPath: NSString?,
    of object: Any?,
    change: NSDictionary?,
    context: UnsafeMutableRawPointer?
  ) {
    _ = keyPath
    _ = context
    kido_fnd_mutex_lock(_mutex)
    guard _active, let cb = _callback else {
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    let target = (object as? NSObject) ?? _object
    kido_fnd_mutex_unlock(_mutex)
    if let t = target {
      cb(t, change)
    }
  }

  internal func invalidate() {
    kido_fnd_mutex_lock(_mutex)
    guard _active else {
      _object = nil
      _callback = nil
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    _active = false
    let obj = _object
    let pathNS = _path._bridgeToObjectiveC()
    _object = nil
    _callback = nil
    kido_fnd_mutex_unlock(_mutex)
    if let o = obj {
      o.removeObserver(self, forKeyPath: pathNS, context: nil)
    }
  }

  deinit {
    invalidate()
    kido_fnd_mutex_destroy(_mutex)
  }
}

open class NSKeyValueObservation: NSObject {
  internal let _proxy: _KidoKVOProxy

  internal init(object: NSObject, keyPath: String, callback: @escaping (NSObject, NSDictionary?) -> Void) {
    self._proxy = _KidoKVOProxy(object: object, keyPath: keyPath, callback: callback)
    super.init()
  }

  internal func _start(options: NSKeyValueObservingOptions) {
    _proxy.start(options: options)
  }

  open func invalidate() {
    _proxy.invalidate()
  }

  deinit {
    _proxy.invalidate()
  }
}

public protocol _KeyValueCodingAndObserving: NSObject {}

extension NSObject: _KeyValueCodingAndObserving {}

extension _KeyValueCodingAndObserving {
  public func observe<Value>(
    _ keyPath: KeyPath<Self, Value>,
    options: NSKeyValueObservingOptions = [],
    changeHandler: @escaping (Self, NSKeyValueObservedChange<Value>) -> Void
  ) -> NSKeyValueObservation {
    let pathStr = _kidoKeyPathString(keyPath)
    let obs = NSKeyValueObservation(object: self, keyPath: pathStr) { [weak self] _, change in
      guard let strongSelf = self else { return }
      let isPriorNum = change?.object(forKey: "notificationIsPrior"._bridgeToObjectiveC()) as? NSNumber
      let isPrior = isPriorNum?.boolValue ?? false
      let rawOld = change?.object(forKey: "old"._bridgeToObjectiveC())
      let oldVal: Value? = (rawOld is NSNull) ? nil : (rawOld as? Value)
      let newVal: Value?
      if isPrior {
        newVal = nil
      } else if let rawNew = change?.object(forKey: "new"._bridgeToObjectiveC()) {
        newVal = (rawNew is NSNull) ? nil : (rawNew as? Value)
      } else if options.contains(.new) || options.contains(.initial) {
        newVal = strongSelf[keyPath: keyPath]
      } else {
        newVal = nil
      }
      changeHandler(strongSelf, NSKeyValueObservedChange(oldValue: oldVal, newValue: newVal, isPrior: isPrior))
    }
    if !pathStr.isEmpty {
      obs._start(options: options)
    } else if options.contains(.initial) {
      let cur = self[keyPath: keyPath]
      changeHandler(self, NSKeyValueObservedChange(oldValue: nil, newValue: cur, isPrior: false))
    }
    return obs
  }
}

private func _kidoKeyPathString<Root, Value>(_ kp: KeyPath<Root, Value>) -> String {
  return kp._kvcKeyPathString ?? ""
}

/* --- NSFastEnumerationIterator / NSEnumerator / NSFileHandle / NSFileManager / NSLog --- */

public struct NSFastEnumerationIterator: IteratorProtocol {
  internal let _enumerator: NSEnumerator

  public init(_ enumerator: NSEnumerator) {
    self._enumerator = enumerator
  }

  public mutating func next() -> Any? {
    return _enumerator.nextObject()
  }
}

extension NSEnumerator {
  public func makeIterator() -> NSFastEnumerationIterator {
    return NSFastEnumerationIterator(self)
  }
}

extension NSFileHandle {
  public func read(upToCount count: Int) throws -> Data? {
    guard count >= 0 else { return nil }
    let nsData = self.readData(ofLength: count)
    if nsData.length == 0 {
      return nil
    }
    return Data._unconditionallyBridgeFromObjectiveC(nsData)
  }

  public func write<T: DataProtocol>(contentsOf data: T) throws {
    let flat = Data(data)
    self.write(flat._bridgeToObjectiveC())
  }
}

extension NSFileManager {
  public func enumerator(
    at url: URL,
    includingPropertiesForKeys keys: [NSURLResourceKey]?,
    options mask: NSDirectoryEnumerationOptions = [],
    errorHandler handler: ((URL, Error) -> Bool)? = nil
  ) -> NSDirectoryEnumerator? {
    _ = keys
    _ = mask
    _ = handler
    return self.enumerator(atPath: url.path._bridgeToObjectiveC())
  }
}

public func NSLog(_ format: String, _ args: CVarArg...) {
  let rendered = _kidoSimpleFormat(format, args)
  let fmtObj = "%s"._bridgeToObjectiveC()
  rendered.withCString { cstr in
    kido_nslog_fmt_cstr(fmtObj, cstr)
  }
}

public func NSLocalizedString(
  _ key: String,
  tableName: String? = nil,
  bundle: NSBundle = NSBundle.main(),
  value: String = "",
  comment: String
) -> String {
  _ = comment
  let res = bundle.localizedString(
    forKey: key._bridgeToObjectiveC(),
    value: value._bridgeToObjectiveC(),
    table: tableName?._bridgeToObjectiveC()
  )
  return String._unconditionallyBridgeFromObjectiveC(res)
}

/* --- String / StringProtocol Foundation extensions & CVarArg / FormatStyle helpers --- */

public protocol _FormatSpecifiable {}
extension Int: _FormatSpecifiable {}

public enum NumberFormatStyleConfiguration {
  public struct Grouping {
    internal let _raw: Int
    public static var never: Grouping { return Grouping(_raw: 0) }
    public static var automatic: Grouping { return Grouping(_raw: 1) }
  }

  public struct Precision {
    internal let _minFrac: Int
    internal let _maxFrac: Int

    public static func fractionLength(_ length: Int) -> Precision {
      return Precision(_minFrac: length, _maxFrac: length)
    }

    public static func fractionLength<R: RangeExpression>(_ limits: R) -> Precision where R.Bound == Int {
      let lo = limits.contains(0) ? 0 : 1
      return Precision(_minFrac: lo, _maxFrac: 6)
    }
  }
}

public protocol FormatStyle {
  associatedtype FormatInput
  associatedtype FormatOutput
  func format(_ value: FormatInput) -> FormatOutput
}

public struct FloatingPointFormatStyle<Value: BinaryFloatingPoint>: FormatStyle {
  public typealias FormatInput = Value
  public typealias FormatOutput = String

  internal var _locale: Locale
  internal var _precision: NumberFormatStyleConfiguration.Precision?
  internal var _grouping: NumberFormatStyleConfiguration.Grouping

  public init(locale: Locale = .autoupdatingCurrent) {
    self._locale = locale
    self._precision = nil
    self._grouping = .automatic
  }

  public func grouping(_ group: NumberFormatStyleConfiguration.Grouping) -> FloatingPointFormatStyle<Value> {
    var copy = self
    copy._grouping = group
    return copy
  }

  public func precision(_ p: NumberFormatStyleConfiguration.Precision) -> FloatingPointFormatStyle<Value> {
    var copy = self
    copy._precision = p
    return copy
  }

  public func format(_ value: Value) -> String {
    let d = Double(value)
    if let p = _precision {
      return _kidoFormatFixed(d, decimals: max(0, min(12, p._maxFrac)))
    }
    return String(d)
  }

  public struct Percent: FormatStyle {
    public typealias FormatInput = Value
    public typealias FormatOutput = String

    internal var _locale: Locale
    internal var _precision: NumberFormatStyleConfiguration.Precision?

    public init(locale: Locale = .autoupdatingCurrent) {
      self._locale = locale
      self._precision = nil
    }

    public func precision(_ p: NumberFormatStyleConfiguration.Precision) -> Percent {
      var copy = self
      copy._precision = p
      return copy
    }

    public func format(_ value: Value) -> String {
      let pct = Double(value) * 100.0
      if !pct.isFinite {
        return String(pct) + "%"
      }
      if let p = _precision {
        return _kidoFormatFixed(pct, decimals: max(0, min(12, p._maxFrac))) + "%"
      }
      let r = pct.rounded()
      if r >= Double(Int.max) || r <= Double(Int.min) {
        return String(r) + "%"
      }
      return "\(Int(r))%"
    }
  }
}

private func _kidoFormatFixed(_ value: Double, decimals: Int) -> String {
  if !value.isFinite { return String(value) }
  let d = max(0, min(12, decimals))
  if d == 0 {
    let r = value.rounded()
    if !r.isFinite || r >= 9.0e18 || r <= -9.0e18 {
      return String(value)
    }
    return String(Int64(r))
  }
  var scale = 1.0
  for _ in 0..<d { scale *= 10.0 }
  let neg = value < 0
  let mag = (abs(value) * scale).rounded()
  if !mag.isFinite || mag >= 9.0e18 {
    return String(value)
  }
  let scaled = Int64(mag)
  let intScale = Int64(scale)
  let whole = scaled / intScale
  var frac = String(scaled % intScale)
  while frac.count < d { frac = "0" + frac }
  return (neg ? "-" : "") + "\(whole).\(frac)"
}

extension BinaryFloatingPoint {
  public func formatted<S: FormatStyle>(_ format: S) -> S.FormatOutput where S.FormatInput == Self {
    return format.format(self)
  }
}

extension BinaryInteger {
  public func formatted() -> String {
    return String(self)
  }
}

private func _kidoSimpleFormat(_ format: String, _ args: [CVarArg]) -> String {
  var out = ""
  var idx = 0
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
    var prec: Int? = nil
    while spec == "-" || spec == "+" || spec == " " || spec == "#" || spec == "0" ||
          (spec >= "0" && spec <= "9") || spec == "." || spec == "l" || spec == "h" || spec == "z" {
      if spec == "." {
        var digits = ""
        while let d = it.next() {
          if d >= "0" && d <= "9" {
            digits.append(d)
          } else {
            spec = d
            break
          }
        }
        prec = Int(digits)
        continue
      }
      guard let after = it.next() else { break }
      spec = after
    }
    if idx < args.count {
      let arg = args[idx]
      idx += 1
      if (spec == "f" || spec == "F"), let d = arg as? Double, let p = prec {
        out.append(_kidoFormatFixed(d, decimals: p))
      } else if (spec == "x" || spec == "X"), let n = arg as? Int {
        let hex = String(n, radix: 16, uppercase: spec == "X")
        out.append(hex)
      } else if (spec == "x" || spec == "X"), let u = arg as? UInt {
        let hex = String(u, radix: 16, uppercase: spec == "X")
        out.append(hex)
      } else {
        out.append(String(describing: arg))
      }
    } else {
      out.append("%")
      out.append(spec)
    }
  }
  return out
}

private func _kidoValidateStrictUTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> String? {
  var i = 0
  let n = bytes.count
  while i < n {
    let b0 = bytes[i]
    if b0 < 0x80 {
      i += 1
    } else if b0 >= 0xc2 && b0 <= 0xdf {
      guard i + 1 < n else { return nil }
      let b1 = bytes[i + 1]
      guard (b1 & 0xc0) == 0x80 else { return nil }
      i += 2
    } else if b0 >= 0xe0 && b0 <= 0xef {
      guard i + 2 < n else { return nil }
      let b1 = bytes[i + 1]
      let b2 = bytes[i + 2]
      guard (b1 & 0xc0) == 0x80 && (b2 & 0xc0) == 0x80 else { return nil }
      if b0 == 0xe0 && b1 < 0xa0 { return nil }
      if b0 == 0xed && b1 >= 0xa0 { return nil }
      i += 3
    } else if b0 >= 0xf0 && b0 <= 0xf4 {
      guard i + 3 < n else { return nil }
      let b1 = bytes[i + 1]
      let b2 = bytes[i + 2]
      let b3 = bytes[i + 3]
      guard (b1 & 0xc0) == 0x80 && (b2 & 0xc0) == 0x80 && (b3 & 0xc0) == 0x80 else { return nil }
      if b0 == 0xf0 && b1 < 0x90 { return nil }
      if b0 == 0xf4 && b1 > 0x8f { return nil }
      i += 4
    } else {
      return nil
    }
  }
  return String(decoding: bytes, as: UTF8.self)
}

extension String {
  public struct Encoding: RawRepresentable, Equatable, Hashable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let ascii = Encoding(rawValue: 1)
    public static let utf8 = Encoding(rawValue: 4)
    public static let isoLatin1 = Encoding(rawValue: 5)
    public static let utf16 = Encoding(rawValue: 10)
    public static let utf32 = Encoding(rawValue: 0x8c000100)
  }

  public struct LocalizationValue: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    public struct StringInterpolation: StringInterpolationProtocol {
      internal var _parts: String = ""

      public init(literalCapacity: Int, interpolationCount: Int) {
        _parts.reserveCapacity(literalCapacity + interpolationCount * 8)
      }

      public mutating func appendLiteral(_ literal: String) {
        _parts.append(literal)
      }

      public mutating func appendInterpolation(_ value: String) {
        _parts.append(value)
      }

      public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T, specifier: String = "") {
        _ = specifier
        _parts.append(String(describing: value))
      }
    }

    internal let _text: String

    public init(stringLiteral value: String) {
      self._text = value
    }

    public init(stringInterpolation: StringInterpolation) {
      self._text = stringInterpolation._parts
    }
  }

  public init(
    localized keyAndValue: LocalizationValue,
    table: String? = nil,
    bundle: NSBundle? = nil,
    locale: Locale = .current,
    comment: StaticString? = nil
  ) {
    _ = locale
    _ = comment
    let b = bundle ?? NSBundle.main()
    let ns = b.localizedString(
      forKey: keyAndValue._text._bridgeToObjectiveC(),
      value: keyAndValue._text._bridgeToObjectiveC(),
      table: table?._bridgeToObjectiveC()
    )
    self = String._unconditionallyBridgeFromObjectiveC(ns)
  }

  public init?(data: __shared Data, encoding: Encoding) {
    if encoding == .ascii {
      let decoded: String? = data.withUnsafeBytes { raw in
        if raw.count == 0 { return "" }
        guard let base = raw.baseAddress else { return "" }
        let buf = UnsafeBufferPointer<UInt8>(start: base.assumingMemoryBound(to: UInt8.self), count: raw.count)
        for b in buf {
          if b >= 0x80 { return nil }
        }
        return String(decoding: buf, as: UTF8.self)
      }
      guard let s = decoded else { return nil }
      self = s
      return
    }
    if encoding == .utf8 {
      let decoded: String? = data.withUnsafeBytes { raw in
        if raw.count == 0 { return "" }
        guard let base = raw.baseAddress else { return "" }
        let buf = UnsafeBufferPointer<UInt8>(start: base.assumingMemoryBound(to: UInt8.self), count: raw.count)
        return _kidoValidateStrictUTF8(buf)
      }
      guard let s = decoded else { return nil }
      self = s
      return
    }
    guard let ns = data.withUnsafeBytes({ raw -> NSString? in
      guard let base = raw.baseAddress else { return NSString(utf8String: "") }
      return NSString(bytes: base, length: raw.count, encoding: encoding.rawValue)
    }) else {
      return nil
    }
    self = String._unconditionallyBridgeFromObjectiveC(ns)
  }

  public init?<S: Sequence>(bytes: __shared S, encoding: Encoding) where S.Element == UInt8 {
    let d = Data(bytes)
    guard let s = String(data: d, encoding: encoding) else {
      return nil
    }
    self = s
  }

  public init(contentsOfFile path: __shared String, encoding enc: Encoding) throws {
    let url = URL(fileURLWithPath: path)
    let data = try Data(contentsOf: url)
    guard let s = String(data: data, encoding: enc) else {
      throw CocoaError(.fileReadUnknown)
    }
    self = s
  }

  public init(format: __shared String, _ arguments: CVarArg...) {
    self = _kidoSimpleFormat(format, arguments)
  }

  public static func localizedStringWithFormat(_ format: String, _ arguments: CVarArg...) -> String {
    return _kidoSimpleFormat(format, arguments)
  }
}

extension String: CVarArg {
  public var _cVarArgEncoding: [Int] {
    /* Retain and autorelease so the bridged NSString remains alive across the
     * C varargs call instead of being immediately deallocated before use. */
    let ptr = Unmanaged.passRetained(self._bridgeToObjectiveC()).autorelease().toOpaque()
    return [Int(bitPattern: ptr)]
  }
}

extension NSStringCompareOptions {
  public static var caseInsensitive: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 1) }
  public static var literal: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 2) }
  public static var backwards: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 4) }
  public static var anchored: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 8) }
  public static var numeric: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 64) }
  public static var diacriticInsensitive: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 128) }
  public static var widthInsensitive: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 256) }
  public static var forcedOrdering: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 512) }
  public static var regularExpression: NSStringCompareOptions { return NSStringCompareOptions(rawValue: 1024) }
}

extension StringProtocol {
  public func components<T: StringProtocol>(separatedBy separator: T) -> [String] {
    let src = String(self)
    let sep = String(separator)
    if sep.isEmpty { return [src] }
    var out: [String] = []
    var start = src.startIndex
    while start <= src.endIndex {
      if let r = src.range(of: sep, options: [], range: start..<src.endIndex, locale: nil) {
        out.append(String(src[start..<r.lowerBound]))
        start = r.upperBound
      } else {
        out.append(String(src[start..<src.endIndex]))
        break
      }
    }
    return out
  }

  public func trimmingCharacters(in set: CharacterSet) -> String {
    let scalars = Array(self.unicodeScalars)
    var lo = 0
    var hi = scalars.count
    while lo < hi && set.contains(scalars[lo]) { lo += 1 }
    while hi > lo && set.contains(scalars[hi - 1]) { hi -= 1 }
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars[lo..<hi])
    return String(view)
  }

  public func data(using encoding: String.Encoding, allowLossyConversion: Bool = false) -> Data? {
    let s = String(self)
    if encoding == .utf8 {
      return Data(s.utf8)
    }
    guard let nsData = s._bridgeToObjectiveC().data(usingEncoding: encoding.rawValue, allowLossyConversion: allowLossyConversion) else {
      return nil
    }
    return Data._unconditionallyBridgeFromObjectiveC(nsData)
  }

  public var removingPercentEncoding: String? {
    let bytes = Array(self.utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var i = 0
    func hexVal(_ b: UInt8) -> UInt8? {
      if b >= 0x30 && b <= 0x39 { return b - 0x30 }
      if b >= 0x61 && b <= 0x66 { return b - 0x61 + 10 }
      if b >= 0x41 && b <= 0x46 { return b - 0x41 + 10 }
      return nil
    }
    while i < bytes.count {
      if bytes[i] == 0x25 { /* % */
        guard i + 2 < bytes.count,
              let hi = hexVal(bytes[i + 1]),
              let lo = hexVal(bytes[i + 2]) else {
          return nil
        }
        out.append((hi << 4) | lo)
        i += 3
      } else {
        out.append(bytes[i])
        i += 1
      }
    }
    return out.withUnsafeBufferPointer { buf in
      return _kidoValidateStrictUTF8(buf)
    }
  }

  public func range<T: StringProtocol>(
    of aString: T,
    options mask: NSStringCompareOptions = [],
    range searchRange: Range<String.Index>? = nil,
    locale: Locale? = nil
  ) -> Range<String.Index>? {
    _ = locale
    let needle = String(aString)
    if needle.isEmpty { return nil }
    let subRange = searchRange ?? (self.startIndex..<self.endIndex)
    guard subRange.lowerBound >= self.startIndex && subRange.upperBound <= self.endIndex else {
      return nil
    }
    let ci = mask.contains(.caseInsensitive)
    let back = mask.contains(.backwards)
    let hSlice = self[subRange]

    if !ci {
      let nChars = Array(needle)
      let hIndices = Array(hSlice.indices)
      let hChars = Array(hSlice)
      if hChars.count < nChars.count { return nil }
      let limit = hChars.count - nChars.count
      if back {
        var i = limit
        while i >= 0 {
          if hChars[i..<(i + nChars.count)].elementsEqual(nChars) {
            let lo = hIndices[i]
            let hi = (i + nChars.count < hIndices.count) ? hIndices[i + nChars.count] : subRange.upperBound
            return lo..<hi
          }
          i -= 1
        }
      } else {
        for i in 0...limit {
          if hChars[i..<(i + nChars.count)].elementsEqual(nChars) {
            let lo = hIndices[i]
            let hi = (i + nChars.count < hIndices.count) ? hIndices[i + nChars.count] : subRange.upperBound
            return lo..<hi
          }
        }
      }
      return nil
    }

    /* Case-insensitive path: track original (start, end) index per folded character so
     * 1-to-many Unicode case-folding expansions never index past original character boundaries. */
    let nChars = Array(needle.lowercased())
    if nChars.isEmpty { return nil }
    var folded: [(Character, String.Index, String.Index)] = []
    var idx = hSlice.startIndex
    while idx < hSlice.endIndex {
      let nextIdx = hSlice.index(after: idx)
      for fc in String(hSlice[idx]).lowercased() {
        folded.append((fc, idx, nextIdx))
      }
      idx = nextIdx
    }
    if folded.count < nChars.count { return nil }
    let limit = folded.count - nChars.count
    func matchesAt(_ start: Int) -> Bool {
      for k in 0..<nChars.count {
        if folded[start + k].0 != nChars[k] { return false }
      }
      return true
    }
    if back {
      var i = limit
      while i >= 0 {
        if matchesAt(i) {
          return folded[i].1..<folded[i + nChars.count - 1].2
        }
        i -= 1
      }
    } else {
      for i in 0...limit {
        if matchesAt(i) {
          return folded[i].1..<folded[i + nChars.count - 1].2
        }
      }
    }
    return nil
  }

  public func replacingOccurrences<Target: StringProtocol, Replacement: StringProtocol>(
    of target: Target,
    with replacement: Replacement,
    options: NSStringCompareOptions = [],
    range searchRange: Range<String.Index>? = nil
  ) -> String {
    let src = String(self)
    let tgt = String(target)
    let rep = String(replacement)
    if tgt.isEmpty { return src }
    let bounds = searchRange ?? (src.startIndex..<src.endIndex)
    var out = String(src[src.startIndex..<bounds.lowerBound])
    var cursor = bounds.lowerBound
    while cursor < bounds.upperBound {
      if let found = src.range(of: tgt, options: options, range: cursor..<bounds.upperBound, locale: nil) {
        out.append(contentsOf: src[cursor..<found.lowerBound])
        out.append(rep)
        cursor = found.upperBound
      } else {
        out.append(contentsOf: src[cursor..<bounds.upperBound])
        break
      }
    }
    out.append(contentsOf: src[bounds.upperBound..<src.endIndex])
    return out
  }

  public func contains<T: StringProtocol>(_ other: T) -> Bool {
    return self.range(of: other, options: [], range: nil, locale: nil) != nil
  }

  public func localizedStandardCompare<T: StringProtocol>(_ string: T) -> NSComparisonResult {
    return String(self)._bridgeToObjectiveC().localizedStandardCompare(String(string)._bridgeToObjectiveC())
  }

  public func localizedStandardContains<T: StringProtocol>(_ string: T) -> Bool {
    return self.range(of: string, options: .caseInsensitive, range: nil, locale: nil) != nil
  }

  public func localizedCaseInsensitiveCompare<T: StringProtocol>(_ string: T) -> NSComparisonResult {
    return String(self)._bridgeToObjectiveC().localizedCaseInsensitiveCompare(String(string)._bridgeToObjectiveC())
  }

  public func localizedCaseInsensitiveContains<T: StringProtocol>(_ string: T) -> Bool {
    return self.range(of: string, options: .caseInsensitive, range: nil, locale: nil) != nil
  }

  public func commonPrefix<T: StringProtocol>(with aString: T, options: NSStringCompareOptions = []) -> String {
    let ci = options.contains(.caseInsensitive)
    var out = ""
    var it1 = self.makeIterator()
    var it2 = aString.makeIterator()
    while let c1 = it1.next(), let c2 = it2.next() {
      let match = ci ? (String(c1).lowercased() == String(c2).lowercased()) : (c1 == c2)
      if !match { break }
      out.append(c1)
    }
    return out
  }

  public func padding<T: StringProtocol>(toLength newLength: Int, withPad padString: T, startingAt padIndex: Int) -> String {
    precondition(padIndex >= 0, "padding startingAt index must be non-negative")
    let src = String(self)
    if newLength <= src.count {
      return String(src.prefix(Swift.max(0, newLength)))
    }
    let padChars = Array(padString)
    if padChars.isEmpty { return src }
    var out = src
    var idx = padIndex % padChars.count
    while out.count < newLength {
      out.append(padChars[idx])
      idx = (idx + 1) % padChars.count
    }
    return out
  }

  public func write(to url: URL, atomically useAuxiliaryFile: Bool, encoding enc: String.Encoding) throws {
    guard let data = self.data(using: enc, allowLossyConversion: false) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url, options: useAuxiliaryFile ? [.atomic] : [])
  }
}

extension NSString {
  public convenience init(stringLiteral value: StaticString) {
    if value.hasPointerRepresentation {
      self.init(utf8String: UnsafeRawPointer(value.utf8Start).assumingMemoryBound(to: CChar.self))!
    } else {
      let s = String(value.unicodeScalar)
      self.init(utf8String: s)!
    }
  }
}

extension NSArray {
  public convenience init(arrayLiteral elements: Any...) {
    let mut = NSMutableArray(capacity: elements.count)
    for elem in elements {
      mut.add(_bridgeAnythingToObjectiveC(elem))
    }
    self.init(array: mut)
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

/* --- NSRunLoop scheduler types & NSURLSession async data(for:delegate:) --- */

extension NSRunLoop {
  public struct SchedulerOptions {
    public init() {}
  }

  public struct SchedulerTimeType: Strideable, Comparable, Hashable {
    public var date: Date

    public init(_ date: Date) {
      self.date = date
    }

    public func distance(to other: SchedulerTimeType) -> Stride {
      return Stride(other.date.timeIntervalSinceReferenceDate - self.date.timeIntervalSinceReferenceDate)
    }

    public func advanced(by n: Stride) -> SchedulerTimeType {
      return SchedulerTimeType(Date(timeIntervalSinceReferenceDate: self.date.timeIntervalSinceReferenceDate + n.timeInterval))
    }

    public static func == (lhs: SchedulerTimeType, rhs: SchedulerTimeType) -> Bool {
      return lhs.date == rhs.date
    }

    public static func < (lhs: SchedulerTimeType, rhs: SchedulerTimeType) -> Bool {
      return lhs.date < rhs.date
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(date)
    }

    public struct Stride: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric,
      ExpressibleByFloatLiteral
    {
      public var timeInterval: Double

      public var magnitude: Double {
        return abs(timeInterval)
      }

      public init(_ timeInterval: Double) {
        self.timeInterval = timeInterval
      }

      public init(integerLiteral value: Int) {
        self.timeInterval = Double(value)
      }

      public init(floatLiteral value: Double) {
        self.timeInterval = value
      }

      public init?<T>(exactly source: T) where T: BinaryInteger {
        guard let v = Double(exactly: source) else { return nil }
        self.timeInterval = v
      }

      public static func seconds(_ s: Int) -> Stride { return Stride(Double(s)) }
      public static func seconds(_ s: Double) -> Stride { return Stride(s) }
      public static func milliseconds(_ ms: Int) -> Stride { return Stride(Double(ms) * 1e-3) }
      public static func microseconds(_ us: Int) -> Stride { return Stride(Double(us) * 1e-6) }
      public static func nanoseconds(_ ns: Int) -> Stride { return Stride(Double(ns) * 1e-9) }

      public static func == (lhs: Stride, rhs: Stride) -> Bool { return lhs.timeInterval == rhs.timeInterval }
      public static func < (lhs: Stride, rhs: Stride) -> Bool { return lhs.timeInterval < rhs.timeInterval }
      public static func + (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.timeInterval + rhs.timeInterval) }
      public static func - (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.timeInterval - rhs.timeInterval) }
      public static func * (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.timeInterval * rhs.timeInterval) }
      public static func *= (lhs: inout Stride, rhs: Stride) { lhs = lhs * rhs }
    }
  }
}

private let kMaxSafeFireSec: NSTimeInterval = 63_113_904_000.0

private func _kidoSafeFireDate(_ refSec: NSTimeInterval) -> NSDate {
  if refSec.isNaN {
    return NSDate()
  }
  if !refSec.isFinite {
    return refSec > 0.0 ? NSDate(timeIntervalSinceReferenceDate: kMaxSafeFireSec) : NSDate()
  }
  let clamped = Swift.min(Swift.max(refSec, -kMaxSafeFireSec), kMaxSafeFireSec)
  return NSDate(timeIntervalSinceReferenceDate: clamped)
}

extension NSRunLoop: Combine.Scheduler {
  public var now: SchedulerTimeType {
    return SchedulerTimeType(Date())
  }

  public var minimumTolerance: SchedulerTimeType.Stride {
    return .seconds(0.0)
  }

  public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
    _ = options
    let timer = NSTimer(fire: NSDate(), interval: 0.0, repeats: false) { _ in
      action()
    }
    self.add(timer, forMode: NSRunLoopMode.defaultRunLoopMode)
  }

  public func schedule(
    after date: SchedulerTimeType,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  ) {
    _ = options
    let fire = _kidoSafeFireDate(date.date.timeIntervalSinceReferenceDate)
    let timer = NSTimer(fire: fire, interval: 0.0, repeats: false) { _ in
      action()
    }
    if tolerance.timeInterval.isFinite && tolerance.timeInterval > 0.0 {
      timer.tolerance = tolerance.timeInterval
    }
    self.add(timer, forMode: NSRunLoopMode.defaultRunLoopMode)
  }

  public func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    _ = options
    let fire = _kidoSafeFireDate(date.date.timeIntervalSinceReferenceDate)
    let step = (interval.timeInterval.isFinite && interval.timeInterval > 0.0)
      ? interval.timeInterval : 0.001
    let timer = NSTimer(fire: fire, interval: step, repeats: true) { _ in
      action()
    }
    if tolerance.timeInterval.isFinite && tolerance.timeInterval > 0.0 {
      timer.tolerance = tolerance.timeInterval
    }
    self.add(timer, forMode: NSRunLoopMode.defaultRunLoopMode)
    return AnyCancellable {
      timer.invalidate()
    }
  }
}

/* --- Combine Publishers: NSNotificationCenter.Publisher, NSTimer.TimerPublisher --- */

private final class _FndNotificationSub<S: Subscriber>: Subscription
  where S.Input == Notification, S.Failure == Never
{
  let combineIdentifier = CombineIdentifier()
  private let _mutex: UnsafeMutableRawPointer
  private var _downstream: S?
  private var _center: NSNotificationCenter?
  private var _token: Any?
  private var _demand: Subscribers.Demand = .none
  private var _cancelled = false

  init(center: NSNotificationCenter, name: NSNotificationName, object: AnyObject?, downstream: S) {
    self._mutex = kido_fnd_mutex_create()
    self._center = center
    self._downstream = downstream
    let obs = center.addObserver(forName: name, object: object, queue: nil) { [weak self] nsNote in
      self?._onNotification(nsNote)
    }
    kido_fnd_mutex_lock(_mutex)
    if _cancelled {
      kido_fnd_mutex_unlock(_mutex)
      center.removeObserver(obs)
    } else {
      _token = obs
      kido_fnd_mutex_unlock(_mutex)
    }
  }

  deinit {
    cancel()
    kido_fnd_mutex_destroy(_mutex)
  }

  private func _onNotification(_ nsNote: NSNotification) {
    kido_fnd_mutex_lock(_mutex)
    guard !_cancelled, let ds = _downstream, _demand > 0 else {
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    _demand -= 1
    kido_fnd_mutex_unlock(_mutex)

    let swiftNote = Notification._unconditionallyBridgeFromObjectiveC(nsNote)
    let more = ds.receive(swiftNote)
    if more > 0 {
      kido_fnd_mutex_lock(_mutex)
      if !_cancelled {
        _demand += more
      }
      kido_fnd_mutex_unlock(_mutex)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    kido_fnd_mutex_lock(_mutex)
    if !_cancelled {
      _demand += demand
    }
    kido_fnd_mutex_unlock(_mutex)
  }

  func cancel() {
    kido_fnd_mutex_lock(_mutex)
    _cancelled = true
    let center = _center
    let tok = _token
    let ds = _downstream
    _center = nil
    _token = nil
    _downstream = nil
    kido_fnd_mutex_unlock(_mutex)
    _ = ds
    if let c = center, let t = tok {
      c.removeObserver(t)
    }
  }
}

extension NSNotificationCenter {
  public struct Publisher: Combine.Publisher {
    public typealias Output = Notification
    public typealias Failure = Never

    public let center: NSNotificationCenter
    public let name: NSNotificationName
    public let object: AnyObject?

    public init(center: NSNotificationCenter, name: NSNotificationName, object: AnyObject? = nil) {
      self.center = center
      self.name = name
      self.object = object
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Notification, S.Failure == Never
    {
      let sub = _FndNotificationSub(
        center: center,
        name: name,
        object: object,
        downstream: subscriber
      )
      subscriber.receive(subscription: sub)
    }
  }

  public func publisher(
    for name: NSNotificationName,
    object: AnyObject? = nil
  ) -> NSNotificationCenter.Publisher {
    return NSNotificationCenter.Publisher(center: self, name: name, object: object)
  }
}

private final class _FndTimerSub: Subscription {
  let combineIdentifier = CombineIdentifier()
  private let _mutex: UnsafeMutableRawPointer
  private var _downstream: AnySubscriber<Date, Never>?
  private var _demand: Subscribers.Demand = .none
  private var _onCancel: ((CombineIdentifier) -> Void)?

  init<S: Subscriber>(downstream: S, onCancel: @escaping (CombineIdentifier) -> Void)
    where S.Input == Date, S.Failure == Never
  {
    self._mutex = kido_fnd_mutex_create()
    self._downstream = AnySubscriber(downstream)
    self._onCancel = onCancel
  }

  deinit {
    kido_fnd_mutex_destroy(_mutex)
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    kido_fnd_mutex_lock(_mutex)
    if _downstream != nil {
      _demand += demand
    }
    kido_fnd_mutex_unlock(_mutex)
  }

  func deliver(_ date: Date) {
    kido_fnd_mutex_lock(_mutex)
    guard let ds = _downstream, _demand > 0 else {
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    _demand -= 1
    kido_fnd_mutex_unlock(_mutex)

    let more = ds.receive(date)
    if more > 0 {
      kido_fnd_mutex_lock(_mutex)
      if _downstream != nil {
        _demand += more
      }
      kido_fnd_mutex_unlock(_mutex)
    }
  }

  func cancel() {
    kido_fnd_mutex_lock(_mutex)
    let ds = _downstream
    _downstream = nil
    let cb = _onCancel
    _onCancel = nil
    kido_fnd_mutex_unlock(_mutex)
    _ = ds
    cb?(combineIdentifier)
  }
}

extension NSTimer {
  public final class TimerPublisher: Combine.ConnectablePublisher {
    public typealias Output = Date
    public typealias Failure = Never

    public let interval: NSTimeInterval
    public let tolerance: NSTimeInterval?
    public let runLoop: NSRunLoop
    public let mode: NSRunLoopMode
    public let options: NSRunLoop.SchedulerOptions?

    private let _mutex: UnsafeMutableRawPointer
    private var _subs: [CombineIdentifier: _FndTimerSub] = [:]
    private var _timer: NSTimer?

    public init(
      interval: NSTimeInterval,
      tolerance: NSTimeInterval? = nil,
      runLoop: NSRunLoop,
      mode: NSRunLoopMode,
      options: NSRunLoop.SchedulerOptions? = nil
    ) {
      self._mutex = kido_fnd_mutex_create()
      self.interval = interval
      self.tolerance = tolerance
      self.runLoop = runLoop
      self.mode = mode
      self.options = options
    }

    deinit {
      kido_fnd_mutex_lock(_mutex)
      let t = _timer
      let oldSubs = _subs
      _timer = nil
      _subs = [:]
      kido_fnd_mutex_unlock(_mutex)
      _ = oldSubs
      t?.invalidate()
      kido_fnd_mutex_destroy(_mutex)
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Date, S.Failure == Never
    {
      let sub = _FndTimerSub(downstream: subscriber) { [weak self] cid in
        guard let self = self else { return }
        kido_fnd_mutex_lock(self._mutex)
        let removed = self._subs.removeValue(forKey: cid)
        kido_fnd_mutex_unlock(self._mutex)
        _ = removed
      }
      kido_fnd_mutex_lock(_mutex)
      _subs[sub.combineIdentifier] = sub
      kido_fnd_mutex_unlock(_mutex)
      subscriber.receive(subscription: sub)
    }

    public func connect() -> Cancellable {
      let step = (interval.isFinite && interval > 0.0) ? interval : 0.001
      let fireDate = _kidoSafeFireDate(Date().timeIntervalSinceReferenceDate + step)
      let timer = NSTimer(fire: fireDate, interval: step, repeats: true) { [weak self] _ in
        self?._fire()
      }
      if let tol = tolerance, tol.isFinite && tol > 0.0 {
        timer.tolerance = tol
      }
      kido_fnd_mutex_lock(_mutex)
      let oldTimer = _timer
      _timer = timer
      kido_fnd_mutex_unlock(_mutex)
      oldTimer?.invalidate()
      runLoop.add(timer, forMode: mode)
      return AnyCancellable { [weak self, weak timer] in
        timer?.invalidate()
        guard let self = self else { return }
        kido_fnd_mutex_lock(self._mutex)
        var droppedTimer: NSTimer?
        if self._timer === timer {
          droppedTimer = self._timer
          self._timer = nil
        }
        kido_fnd_mutex_unlock(self._mutex)
        _ = droppedTimer
      }
    }

    private func _fire() {
      kido_fnd_mutex_lock(_mutex)
      let snapshot = Array(_subs.values)
      kido_fnd_mutex_unlock(_mutex)
      let now = Date()
      for sub in snapshot {
        sub.deliver(now)
      }
    }
  }

  public static func publish(
    every interval: NSTimeInterval,
    tolerance: NSTimeInterval? = nil,
    on runLoop: NSRunLoop,
    in mode: NSRunLoopMode,
    options: NSRunLoop.SchedulerOptions? = nil
  ) -> NSTimer.TimerPublisher {
    return NSTimer.TimerPublisher(
      interval: interval,
      tolerance: tolerance,
      runLoop: runLoop,
      mode: mode,
      options: options
    )
  }
}

private final class _KidoSessionTaskBox: @unchecked Sendable {
  private let _mutex: UnsafeMutableRawPointer
  private var _task: NSURLSessionDataTask?
  private var _cancelled: Bool = false

  init() {
    self._mutex = kido_fnd_mutex_create()
  }

  deinit {
    kido_fnd_mutex_destroy(_mutex)
  }

  func setTask(_ task: NSURLSessionDataTask) -> Bool {
    kido_fnd_mutex_lock(_mutex)
    let prev = _task
    _task = task
    let wasCancelled = _cancelled
    kido_fnd_mutex_unlock(_mutex)
    _ = prev
    return wasCancelled
  }

  func clearTask() {
    kido_fnd_mutex_lock(_mutex)
    let prev = _task
    _task = nil
    kido_fnd_mutex_unlock(_mutex)
    _ = prev
  }

  func cancel() {
    kido_fnd_mutex_lock(_mutex)
    _cancelled = true
    let t = _task
    _task = nil
    kido_fnd_mutex_unlock(_mutex)
    t?.cancel()
  }
}

extension NSURLSession {
  public func data(
    for request: URLRequest,
    delegate: NSURLSessionTaskDelegate? = nil
  ) async throws -> (Data, NSURLResponse) {
    _ = delegate
    let box = _KidoSessionTaskBox()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = self.dataTask(with: request._bridgeToObjectiveC()) { nsData, nsResp, nsErr in
          box.clearTask()
          if let err = nsErr {
            continuation.resume(throwing: _convertNSErrorToError(err))
            return
          }
          guard let resp = nsResp else {
            continuation.resume(throwing: URLError(.unknown))
            return
          }
          let swiftData = nsData.map { Data._unconditionallyBridgeFromObjectiveC($0) } ?? Data()
          continuation.resume(returning: (swiftData, resp))
        }
        if box.setTask(task) {
          task.cancel()
        } else {
          task.resume()
        }
      }
    } onCancel: {
      box.cancel()
    }
  }

  public struct DataTaskPublisher: Combine.Publisher {
    public typealias Output = (data: Data, response: NSURLResponse)
    public typealias Failure = URLError

    public let request: URLRequest
    public let session: NSURLSession

    public init(request: URLRequest, session: NSURLSession) {
      self.request = request
      self.session = session
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let sub = _FndDataTaskSub(request: request, session: session, downstream: subscriber)
      subscriber.receive(subscription: sub)
    }
  }

  public func dataTaskPublisher(for request: URLRequest) -> NSURLSession.DataTaskPublisher {
    return NSURLSession.DataTaskPublisher(request: request, session: self)
  }

  public func dataTaskPublisher(for url: URL) -> NSURLSession.DataTaskPublisher {
    return NSURLSession.DataTaskPublisher(request: URLRequest(url: url), session: self)
  }
}

private final class _FndDataTaskSub<S: Subscriber>: Subscription
  where S.Input == (data: Data, response: NSURLResponse), S.Failure == URLError
{
  let combineIdentifier = CombineIdentifier()
  private let _mutex: UnsafeMutableRawPointer
  private let _request: URLRequest
  private let _session: NSURLSession
  private var _downstream: S?
  private var _task: NSURLSessionDataTask?
  private var _started = false
  private var _cancelled = false

  init(request: URLRequest, session: NSURLSession, downstream: S) {
    self._mutex = kido_fnd_mutex_create()
    self._request = request
    self._session = session
    self._downstream = downstream
  }

  deinit {
    cancel()
    kido_fnd_mutex_destroy(_mutex)
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    kido_fnd_mutex_lock(_mutex)
    if _cancelled || _started {
      kido_fnd_mutex_unlock(_mutex)
      return
    }
    _started = true
    kido_fnd_mutex_unlock(_mutex)

    let task = _session.dataTask(with: _request._bridgeToObjectiveC()) { [weak self] nsData, nsResp, nsErr in
      guard let self = self else { return }
      kido_fnd_mutex_lock(self._mutex)
      if self._cancelled {
        kido_fnd_mutex_unlock(self._mutex)
        return
      }
      self._cancelled = true
      let ds = self._downstream
      let oldTask = self._task
      self._downstream = nil
      self._task = nil
      kido_fnd_mutex_unlock(self._mutex)
      _ = oldTask

      guard let d = ds else { return }
      if let err = nsErr {
        let code = URLError.Code(rawValue: err.code)
        d.receive(completion: .failure(URLError(code, userInfo: [:])))
        return
      }
      guard let resp = nsResp else {
        d.receive(completion: .failure(URLError(.unknown)))
        return
      }
      let data = nsData.map { Data._unconditionallyBridgeFromObjectiveC($0) } ?? Data()
      _ = d.receive((data: data, response: resp))
      d.receive(completion: .finished)
    }

    kido_fnd_mutex_lock(_mutex)
    if _cancelled {
      kido_fnd_mutex_unlock(_mutex)
      task.cancel()
    } else {
      _task = task
      kido_fnd_mutex_unlock(_mutex)
      task.resume()
    }
  }

  func cancel() {
    kido_fnd_mutex_lock(_mutex)
    _cancelled = true
    let t = _task
    let ds = _downstream
    _task = nil
    _downstream = nil
    kido_fnd_mutex_unlock(_mutex)
    _ = ds
    t?.cancel()
  }
}

/* --- NSCoder Typed Secure-Coding Extension --- */

extension NSCoder {
  public func decodeObject<DecodedObjectType: NSObject & NSCoding>(
    of cls: DecodedObjectType.Type,
    forKey key: String
  ) -> DecodedObjectType? {
    return self.decodeObject(of: cls as AnyClass, forKey: key._bridgeToObjectiveC()) as? DecodedObjectType
  }
}
