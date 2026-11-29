/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift Network overlay (libswiftNetwork.dylib) matching
 * Darwin Swift 5/6 resilient ABI for NWEndpoint, NWParameters,
 * NWConnection, NWListener, NWBrowser, NWPath, and NWPathMonitor.
 */
import Darwin
import Foundation
import KidoNetworkShim

private final class _NWLock {
  private let handle: UnsafeMutableRawPointer

  init() {
    self.handle = kido_nw_lock_create()
  }

  deinit {
    kido_nw_lock_destroy(handle)
  }

  func withLock<R>(_ body: () -> R) -> R {
    kido_nw_lock_lock(handle)
    defer { kido_nw_lock_unlock(handle) }
    return body()
  }
}

public enum NWError: Error, Equatable {
  case posix(POSIXErrorCode)
  case dns(Int32)
  case tls(Int32)
}

public struct IPv4Address: Equatable, Hashable {
  private let storage: [UInt8]

  public var rawValue: Data {
    Data(storage)
  }

  public init?(_ string: String) {
    var out = [UInt8](repeating: 0, count: 4)
    let ok = string.withCString { cstr in
      out.withUnsafeMutableBufferPointer { dst in
        kido_nw_parse_ipv4(cstr, dst.baseAddress!)
      }
    }
    guard ok else { return nil }
    self.storage = out
  }

  public init?(_ rawValue: Data) {
    let bytes = Array(rawValue)
    guard bytes.count == 4 else { return nil }
    self.storage = bytes
  }

  public static func == (lhs: IPv4Address, rhs: IPv4Address) -> Bool {
    lhs.storage == rhs.storage
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(storage)
  }
}

public struct IPv6Address: Equatable, Hashable {
  private let storage: [UInt8]

  public var rawValue: Data {
    Data(storage)
  }

  public init?(_ string: String) {
    var out = [UInt8](repeating: 0, count: 16)
    let ok = string.withCString { cstr in
      out.withUnsafeMutableBufferPointer { dst in
        kido_nw_parse_ipv6(cstr, dst.baseAddress!)
      }
    }
    guard ok else { return nil }
    self.storage = out
  }

  public init?(_ rawValue: Data) {
    let bytes = Array(rawValue)
    guard bytes.count == 16 else { return nil }
    self.storage = bytes
  }

  public static func == (lhs: IPv6Address, rhs: IPv6Address) -> Bool {
    lhs.storage == rhs.storage
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(storage)
  }
}

public struct NWInterface: Equatable, Hashable {
  public enum InterfaceType: Equatable, Hashable {
    case other
    case wifi
    case cellular
    case wiredEthernet
    case loopback
  }

  public let name: String
  public let type: InterfaceType
  public let index: Int

  internal init(name: String, type: InterfaceType, index: Int) {
    self.name = name
    self.type = type
    self.index = index
  }
}

public struct NWTXTRecord: Equatable, Hashable {
  private let entries: [String: String]

  public init(_ dictionary: [String: String] = [:]) {
    self.entries = dictionary
  }

  public subscript(key: String) -> String? {
    entries[key]
  }
}

public enum NWEndpoint: Equatable, Hashable {
  public enum Host: Equatable, Hashable, ExpressibleByStringLiteral {
    case name(String, NWInterface?)
    case ipv4(IPv4Address)
    case ipv6(IPv6Address)

    public init(_ string: String) {
      if let v4 = IPv4Address(string) {
        self = .ipv4(v4)
      } else if let v6 = IPv6Address(string) {
        self = .ipv6(v6)
      } else {
        self = .name(string, nil)
      }
    }

    public init(stringLiteral value: String) {
      self.init(value)
    }
  }

  public struct Port: RawRepresentable, Equatable, Hashable, ExpressibleByIntegerLiteral {
    public let rawValue: UInt16

    public static let any = Port(unchecked: 0)

    private init(unchecked rawValue: UInt16) {
      self.rawValue = rawValue
    }

    public init?(rawValue: UInt16) {
      guard rawValue != 0 else { return nil }
      self.rawValue = rawValue
    }

    public init(integerLiteral value: UInt16) {
      self.rawValue = value
    }
  }

  case hostPort(host: Host, port: Port)
  case service(name: String, type: String, domain: String, interface: NWInterface?)
  case unix(path: String)

  public static func == (lhs: NWEndpoint, rhs: NWEndpoint) -> Bool {
    switch (lhs, rhs) {
    case let (.hostPort(h1, p1), .hostPort(h2, p2)):
      return h1 == h2 && p1 == p2
    case let (.service(n1, t1, d1, i1), .service(n2, t2, d2, i2)):
      return n1 == n2 && t1 == t2 && d1 == d2 && i1 == i2
    case let (.unix(p1), .unix(p2)):
      return p1 == p2
    default:
      return false
    }
  }
}

public struct NWPath: Equatable {
  public enum Status: Equatable {
    case satisfied
    case unsatisfied
    case requiresConnection

    public static func == (lhs: Status, rhs: Status) -> Bool {
      switch (lhs, rhs) {
      case (.satisfied, .satisfied), (.unsatisfied, .unsatisfied),
           (.requiresConnection, .requiresConnection):
        return true
      default:
        return false
      }
    }
  }

  public let status: Status
  public let availableInterfaces: [NWInterface]
  public let remoteEndpoint: NWEndpoint?

  internal init(
    status: Status,
    availableInterfaces: [NWInterface] = [],
    remoteEndpoint: NWEndpoint? = nil
  ) {
    self.status = status
    self.availableInterfaces = availableInterfaces
    self.remoteEndpoint = remoteEndpoint
  }
}

public final class NWPathMonitor {
  private let _lock = _NWLock()
  private var _pathUpdateHandler: ((NWPath) -> Void)? = nil
  private var _isCancelled = false

  public var pathUpdateHandler: ((NWPath) -> Void)? {
    get { _lock.withLock { _pathUpdateHandler } }
    set { _lock.withLock { _pathUpdateHandler = newValue } }
  }

  public init() {}

  public func start(queue: OS_dispatch_queue) {
    let shouldDispatch = _lock.withLock { !_isCancelled }
    guard shouldDispatch else { return }
    let path = NWPath(
      status: .satisfied,
      availableInterfaces: [NWInterface(name: "lo0", type: .loopback, index: 1)]
    )
    kido_nw_dispatch_async(queue) {
      let handler: ((NWPath) -> Void)? = self._lock.withLock {
        self._isCancelled ? nil : self._pathUpdateHandler
      }
      handler?(path)
    }
  }

  public func cancel() {
    _lock.withLock {
      guard !_isCancelled else { return }
      _isCancelled = true
      _pathUpdateHandler = nil
    }
  }
}

open class NWProtocolDefinition {
  internal init() {}
}

open class NWProtocolOptions {
  public init() {}
}

open class NWProtocolMetadata {
  internal init() {}
}

open class NWProtocolTCP {
  public static let definition = NWProtocolDefinition()

  open class Options: NWProtocolOptions {
    open var noDelay: Bool = false
    open var enableKeepalive: Bool = false
    open var keepaliveIdle: Int = 0
    open var keepaliveInterval: Int = 0
    open var keepaliveCount: Int = 0
    open var connectionTimeout: Int = 0
    open var connectionDropTime: Int = 0

    public override init() {
      super.init()
    }
  }
}

open class NWProtocolTLS {
  public static let definition = NWProtocolDefinition()

  open class Options: NWProtocolOptions {
    private let _secOptions: OS_sec_protocol_options

    open var securityProtocolOptions: OS_sec_protocol_options {
      _secOptions
    }

    public override init() {
      self._secOptions = kido_nw_create_sec_protocol_options()
      super.init()
    }
  }

  open class Metadata: NWProtocolMetadata {
    private let _secMetadata: OS_sec_protocol_metadata

    open var securityProtocolMetadata: OS_sec_protocol_metadata {
      _secMetadata
    }

    internal override init() {
      self._secMetadata = kido_nw_create_sec_protocol_metadata()
      super.init()
    }
  }
}

public final class NWParameters {
  public static var tcp: NWParameters {
    NWParameters()
  }

  public var includePeerToPeer: Bool = false
  public var allowLocalEndpointReuse: Bool = false
  public var requiredLocalEndpoint: NWEndpoint? = nil
  public var prohibitedInterfaceTypes: [NWInterface.InterfaceType]? = nil

  public init() {}

  public convenience init(
    tls: NWProtocolTLS.Options?,
    tcp: NWProtocolTCP.Options = NWProtocolTCP.Options()
  ) {
    _ = tls
    _ = tcp
    self.init()
  }
}

public final class NWConnection {
  public enum State: Equatable {
    case setup
    case waiting(NWError)
    case preparing
    case ready
    case failed(NWError)
    case cancelled
  }

  public final class ContentContext {
    public static let defaultMessage = ContentContext()
    internal init() {}
  }

  public enum SendCompletion {
    case contentProcessed((NWError?) -> Void)
    case idempotent
  }

  public let endpoint: NWEndpoint
  private let _lock = _NWLock()
  private var _stateUpdateHandler: ((State) -> Void)? = nil
  private var _currentPath: NWPath? = nil
  private var _queue: OS_dispatch_queue? = nil
  private var _isCancelled = false

  public var stateUpdateHandler: ((State) -> Void)? {
    get { _lock.withLock { _stateUpdateHandler } }
    set { _lock.withLock { _stateUpdateHandler = newValue } }
  }

  public var currentPath: NWPath? {
    get { _lock.withLock { _currentPath } }
    set { _lock.withLock { _currentPath = newValue } }
  }

  public init(to endpoint: NWEndpoint, using parameters: NWParameters) {
    _ = parameters
    self.endpoint = endpoint
  }

  public convenience init(
    host: NWEndpoint.Host,
    port: NWEndpoint.Port,
    using parameters: NWParameters
  ) {
    self.init(to: .hostPort(host: host, port: port), using: parameters)
  }

  public func start(queue: OS_dispatch_queue) {
    let shouldStart = _lock.withLock { () -> Bool in
      guard !_isCancelled else { return false }
      _queue = queue
      return true
    }
    guard shouldStart else { return }
    kido_nw_dispatch_async(queue) {
      let handler: ((State) -> Void)? = self._lock.withLock {
        self._isCancelled ? nil : self._stateUpdateHandler
      }
      handler?(.failed(.posix(.ECONNREFUSED)))
    }
  }

  public func cancel() {
    let (handler, q): (((State) -> Void)?, OS_dispatch_queue?) = _lock.withLock {
      guard !_isCancelled else { return (nil, nil) }
      _isCancelled = true
      let h = _stateUpdateHandler
      let queue = _queue
      _stateUpdateHandler = nil
      return (h, queue)
    }
    if let q = q, let handler = handler {
      kido_nw_dispatch_async(q) {
        handler(.cancelled)
      }
    }
  }

  public func forceCancel() {
    cancel()
  }

  public func send(
    content: Data?,
    contentContext: ContentContext = .defaultMessage,
    isComplete: Bool = true,
    completion: SendCompletion
  ) {
    _ = content
    _ = contentContext
    _ = isComplete
    if case let .contentProcessed(cb) = completion {
      let q = _lock.withLock { _queue }
      if let q = q {
        kido_nw_dispatch_async(q) {
          cb(.posix(.ENOTCONN))
        }
      } else {
        cb(.posix(.ENOTCONN))
      }
    }
  }

  public func receive(
    minimumIncompleteLength: Int,
    maximumLength: Int,
    completion: @escaping (Data?, ContentContext?, Bool, NWError?) -> Void
  ) {
    _ = minimumIncompleteLength
    _ = maximumLength
    let q = _lock.withLock { _queue }
    if let q = q {
      kido_nw_dispatch_async(q) {
        completion(nil, nil, true, .posix(.ENOTCONN))
      }
    } else {
      completion(nil, nil, true, .posix(.ENOTCONN))
    }
  }

  public func metadata(definition: NWProtocolDefinition) -> NWProtocolMetadata? {
    _ = definition
    return nil
  }
}

public final class NWListener {
  public enum State: Equatable {
    case setup
    case waiting(NWError)
    case ready
    case failed(NWError)
    case cancelled
  }

  public struct Service {
    public let name: String?
    public let type: String
    public let domain: String?
    public let txtRecord: Data?

    public init(
      name: String? = nil,
      type: String,
      domain: String? = nil,
      txtRecord: Data? = nil
    ) {
      self.name = name
      self.type = type
      self.domain = domain
      self.txtRecord = txtRecord
    }
  }

  private let _lock = _NWLock()
  private var _stateUpdateHandler: ((State) -> Void)? = nil
  private var _newConnectionHandler: ((NWConnection) -> Void)? = nil
  private var _service: Service? = nil
  private var _port: NWEndpoint.Port?
  private var _queue: OS_dispatch_queue? = nil
  private var _isCancelled = false

  public var stateUpdateHandler: ((State) -> Void)? {
    get { _lock.withLock { _stateUpdateHandler } }
    set { _lock.withLock { _stateUpdateHandler = newValue } }
  }

  public var newConnectionHandler: ((NWConnection) -> Void)? {
    get { _lock.withLock { _newConnectionHandler } }
    set { _lock.withLock { _newConnectionHandler = newValue } }
  }

  public var service: Service? {
    get { _lock.withLock { _service } }
    set { _lock.withLock { _service = newValue } }
  }

  public var port: NWEndpoint.Port? {
    get { _lock.withLock { _port } }
    set { _lock.withLock { _port = newValue } }
  }

  public init(using parameters: NWParameters, on port: NWEndpoint.Port = .any) throws {
    _ = parameters
    self._port = port
  }

  public func start(queue: OS_dispatch_queue) {
    let shouldStart = _lock.withLock { () -> Bool in
      guard !_isCancelled else { return false }
      _queue = queue
      return true
    }
    guard shouldStart else { return }
    kido_nw_dispatch_async(queue) {
      let handler: ((State) -> Void)? = self._lock.withLock {
        self._isCancelled ? nil : self._stateUpdateHandler
      }
      handler?(.failed(.posix(.ENOSYS)))
    }
  }

  public func cancel() {
    let (handler, q): (((State) -> Void)?, OS_dispatch_queue?) = _lock.withLock {
      guard !_isCancelled else { return (nil, nil) }
      _isCancelled = true
      let h = _stateUpdateHandler
      let queue = _queue
      _stateUpdateHandler = nil
      _newConnectionHandler = nil
      return (h, queue)
    }
    if let q = q, let handler = handler {
      kido_nw_dispatch_async(q) {
        handler(.cancelled)
      }
    }
  }
}

public final class NWBrowser {
  public enum State: Equatable {
    case setup
    case ready
    case failed(NWError)
    case cancelled
    case waiting(NWError)
  }

  public enum Descriptor {
    case bonjour(type: String, domain: String?)
    case bonjourWithTXTRecord(type: String, domain: String?)
  }

  public struct Result: Hashable {
    public enum Metadata: Hashable {
      case none
      case bonjour(NWTXTRecord)
    }

    public enum Change: Hashable {
      public struct Flags: OptionSet, Hashable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) {
          self.rawValue = rawValue
        }

        public static let identical = Flags(rawValue: 0x01)
        public static let metadataChanged = Flags(rawValue: 0x02)
        public static let interfaceAdded = Flags(rawValue: 0x04)
        public static let interfaceRemoved = Flags(rawValue: 0x08)
      }

      case identical
      case added(Result)
      case removed(Result)
      case changed(old: Result, new: Result, flags: Flags)
    }

    public let endpoint: NWEndpoint
    public let metadata: Metadata

    internal init(endpoint: NWEndpoint, metadata: Metadata) {
      self.endpoint = endpoint
      self.metadata = metadata
    }
  }

  private let _lock = _NWLock()
  private var _stateUpdateHandler: ((State) -> Void)? = nil
  private var _browseResultsChangedHandler: ((Set<Result>, Set<Result.Change>) -> Void)? = nil
  private var _queue: OS_dispatch_queue? = nil
  private var _isCancelled = false

  public var stateUpdateHandler: ((State) -> Void)? {
    get { _lock.withLock { _stateUpdateHandler } }
    set { _lock.withLock { _stateUpdateHandler = newValue } }
  }

  public var browseResultsChangedHandler: ((Set<Result>, Set<Result.Change>) -> Void)? {
    get { _lock.withLock { _browseResultsChangedHandler } }
    set { _lock.withLock { _browseResultsChangedHandler = newValue } }
  }

  public init(for descriptor: Descriptor, using parameters: NWParameters) {
    _ = descriptor
    _ = parameters
  }

  public func start(queue: OS_dispatch_queue) {
    let shouldStart = _lock.withLock { () -> Bool in
      guard !_isCancelled else { return false }
      _queue = queue
      return true
    }
    guard shouldStart else { return }
    kido_nw_dispatch_async(queue) {
      let handler: ((State) -> Void)? = self._lock.withLock {
        self._isCancelled ? nil : self._stateUpdateHandler
      }
      handler?(.failed(.posix(.ENOSYS)))
    }
  }

  public func cancel() {
    let (handler, q): (((State) -> Void)?, OS_dispatch_queue?) = _lock.withLock {
      guard !_isCancelled else { return (nil, nil) }
      _isCancelled = true
      let h = _stateUpdateHandler
      let queue = _queue
      _stateUpdateHandler = nil
      _browseResultsChangedHandler = nil
      return (h, queue)
    }
    if let q = q, let handler = handler {
      kido_nw_dispatch_async(q) {
        handler(.cancelled)
      }
    }
  }
}
