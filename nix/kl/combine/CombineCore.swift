/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Combine.framework core protocols, subjects, schedulers,
 * ObservableObject, and @Published implementation.
 */

@_implementationOnly import KidoCombineHelpers

/* --- Internal Thread-Safe Non-Recursive Mutex --- */

internal final class _CombineLock: @unchecked Sendable {
  private let _raw: UnsafeMutableRawPointer

  internal init() {
    self._raw = kido_combine_mutex_create()
  }

  deinit {
    kido_combine_mutex_destroy(_raw)
  }

  @inline(__always)
  internal func lock() {
    kido_combine_mutex_lock(_raw)
  }

  @inline(__always)
  internal func unlock() {
    kido_combine_mutex_unlock(_raw)
  }

  @discardableResult
  @inline(__always)
  internal func withLock<R>(_ body: () throws -> R) rethrows -> R {
    lock()
    defer { unlock() }
    return try body()
  }
}

/* --- CombineIdentifier & Cancellable --- */

@frozen
public struct CombineIdentifier: Hashable, CustomStringConvertible {
  @usableFromInline
  internal let _raw: UInt64

  public init() {
    self._raw = kido_combine_next_id()
  }

  public init(_ obj: AnyObject) {
    self._raw = UInt64(UInt(bitPattern: ObjectIdentifier(obj)))
  }

  public var description: String {
    return "0x" + String(_raw, radix: 16)
  }
}

public protocol CustomCombineIdentifierConvertible {
  var combineIdentifier: CombineIdentifier { get }
}

extension CustomCombineIdentifierConvertible where Self: AnyObject {
  public var combineIdentifier: CombineIdentifier {
    return CombineIdentifier(self)
  }
}

public protocol Cancellable {
  func cancel()
}

public final class AnyCancellable: Cancellable, Hashable {
  private let _lock = _CombineLock()
  private var _cancel: (() -> Void)?

  public init(_ cancel: @escaping () -> Void) {
    self._cancel = cancel
  }

  public init<C: Cancellable>(_ canceller: C) {
    self._cancel = { canceller.cancel() }
  }

  deinit {
    cancel()
  }

  public func cancel() {
    let fn: (() -> Void)? = _lock.withLock {
      let current = _cancel
      _cancel = nil
      return current
    }
    fn?()
  }

  public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool {
    return ObjectIdentifier(lhs) == ObjectIdentifier(rhs)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }

  public func store(in set: inout Set<AnyCancellable>) {
    set.insert(self)
  }

  public func store<C: RangeReplaceableCollection>(in collection: inout C)
    where C.Element == AnyCancellable
  {
    collection.append(self)
  }
}

/* --- Subscribers Namespace: Demand, Completion, Sink, Assign --- */

public enum Subscribers {}

extension Subscribers {
  @frozen
  public struct Demand: Equatable, Comparable, Hashable, CustomStringConvertible {
    /* Apple Combine ABI bit representation: 0..Int.max are finite counts;
     * 0x8000000000000000 (UInt(Int.max) + 1) is .unlimited. */
    @usableFromInline
    internal let rawValue: UInt

    @inline(__always)
    private static var _unlimRaw: UInt {
      return UInt(Int.max) &+ 1
    }

    @inline(__always)
    private var _isUnlimited: Bool {
      return rawValue >= Self._unlimRaw
    }

    @usableFromInline
    internal init(rawValue: UInt) {
      self.rawValue = rawValue
    }

    public static let unlimited = Demand(rawValue: UInt(Int.max) &+ 1)
    public static let none = Demand(rawValue: 0)

    public static func max(_ value: Int) -> Demand {
      precondition(value >= 0, "Demand.max must be non-negative")
      return Demand(rawValue: UInt(value))
    }

    public var max: Int? {
      if _isUnlimited { return nil }
      return Int(rawValue)
    }

    public var description: String {
      if _isUnlimited { return "unlimited" }
      return "max(\(rawValue))"
    }

    public static func == (lhs: Demand, rhs: Demand) -> Bool {
      if lhs._isUnlimited && rhs._isUnlimited { return true }
      return lhs.rawValue == rhs.rawValue
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(_isUnlimited ? Self._unlimRaw : rawValue)
    }

    public static func < (lhs: Demand, rhs: Demand) -> Bool {
      if lhs._isUnlimited { return false }
      if rhs._isUnlimited { return true }
      return lhs.rawValue < rhs.rawValue
    }

    public static func < (lhs: Demand, rhs: Int) -> Bool {
      if lhs._isUnlimited { return false }
      if rhs < 0 { return false }
      return lhs.rawValue < UInt(rhs)
    }

    public static func <= (lhs: Demand, rhs: Int) -> Bool {
      if lhs._isUnlimited { return false }
      if rhs < 0 { return false }
      return lhs.rawValue <= UInt(rhs)
    }

    public static func > (lhs: Demand, rhs: Int) -> Bool {
      if lhs._isUnlimited { return true }
      if rhs < 0 { return true }
      return lhs.rawValue > UInt(rhs)
    }

    public static func >= (lhs: Demand, rhs: Int) -> Bool {
      if lhs._isUnlimited { return true }
      if rhs < 0 { return true }
      return lhs.rawValue >= UInt(rhs)
    }

    public static func == (lhs: Demand, rhs: Int) -> Bool {
      if lhs._isUnlimited || rhs < 0 { return false }
      return lhs.rawValue == UInt(rhs)
    }

    public static func != (lhs: Demand, rhs: Int) -> Bool {
      return !(lhs == rhs)
    }

    public static func + (lhs: Demand, rhs: Demand) -> Demand {
      if lhs._isUnlimited || rhs._isUnlimited {
        return .unlimited
      }
      let (sum, overflow) = lhs.rawValue.addingReportingOverflow(rhs.rawValue)
      return overflow || sum >= Self._unlimRaw ? .unlimited : Demand(rawValue: sum)
    }

    public static func += (lhs: inout Demand, rhs: Demand) {
      lhs = lhs + rhs
    }

    public static func + (lhs: Demand, rhs: Int) -> Demand {
      if lhs._isUnlimited { return .unlimited }
      if rhs >= 0 {
        let (sum, overflow) = lhs.rawValue.addingReportingOverflow(UInt(rhs))
        return overflow || sum >= Self._unlimRaw ? .unlimited : Demand(rawValue: sum)
      }
      let mag = rhs.magnitude
      return lhs.rawValue <= mag ? .none : Demand(rawValue: lhs.rawValue - mag)
    }

    public static func += (lhs: inout Demand, rhs: Int) {
      lhs = lhs + rhs
    }

    public static func - (lhs: Demand, rhs: Demand) -> Demand {
      if lhs._isUnlimited { return .unlimited }
      if rhs._isUnlimited || rhs.rawValue >= lhs.rawValue { return .none }
      return Demand(rawValue: lhs.rawValue - rhs.rawValue)
    }

    public static func -= (lhs: inout Demand, rhs: Demand) {
      lhs = lhs - rhs
    }

    public static func - (lhs: Demand, rhs: Int) -> Demand {
      if lhs._isUnlimited { return .unlimited }
      if rhs < 0 {
        let (sum, overflow) = lhs.rawValue.addingReportingOverflow(rhs.magnitude)
        return overflow || sum >= Self._unlimRaw ? .unlimited : Demand(rawValue: sum)
      }
      let sub = UInt(rhs)
      return sub >= lhs.rawValue ? .none : Demand(rawValue: lhs.rawValue - sub)
    }

    public static func -= (lhs: inout Demand, rhs: Int) {
      lhs = lhs - rhs
    }

    public static func * (lhs: Demand, rhs: Int) -> Demand {
      if lhs._isUnlimited { return .unlimited }
      if rhs <= 0 { return .none }
      let (prod, overflow) = lhs.rawValue.multipliedReportingOverflow(by: UInt(rhs))
      return overflow || prod >= Self._unlimRaw ? .unlimited : Demand(rawValue: prod)
    }

    public static func *= (lhs: inout Demand, rhs: Int) {
      lhs = lhs * rhs
    }
  }

  @frozen
  public enum Completion<Failure: Error> {
    case finished
    case failure(Failure)
  }
}

extension Subscribers.Completion: Equatable where Failure: Equatable {
  public static func == (lhs: Subscribers.Completion<Failure>, rhs: Subscribers.Completion<Failure>) -> Bool {
    switch (lhs, rhs) {
    case (.finished, .finished):
      return true
    case (.failure(let a), .failure(let b)):
      return a == b
    default:
      return false
    }
  }
}

extension Subscribers.Completion: Hashable where Failure: Hashable {
  public func hash(into hasher: inout Hasher) {
    switch self {
    case .finished:
      hasher.combine(0 as UInt8)
    case .failure(let err):
      hasher.combine(1 as UInt8)
      hasher.combine(err)
    }
  }
}

/* --- Core Protocols: Subscription, Subscriber, Publisher --- */

public protocol Subscription: Cancellable, CustomCombineIdentifierConvertible {
  func request(_ demand: Subscribers.Demand)
}

public enum Subscriptions {}

extension Subscriptions {
  private final class _EmptySubscription: Subscription {
    let combineIdentifier = CombineIdentifier()
    func request(_ demand: Subscribers.Demand) {}
    func cancel() {}
  }

  public static var empty: Subscription {
    return _EmptySubscription()
  }
}

public protocol Subscriber<Input, Failure>: CustomCombineIdentifierConvertible {
  associatedtype Input
  associatedtype Failure: Error

  func receive(subscription: Subscription)
  func receive(_ input: Input) -> Subscribers.Demand
  func receive(completion: Subscribers.Completion<Failure>)
}

extension Subscriber where Input == Void {
  public func receive() -> Subscribers.Demand {
    return receive(())
  }
}

public protocol Publisher<Output, Failure> {
  associatedtype Output
  associatedtype Failure: Error

  func receive<S: Subscriber>(subscriber: S)
    where Self.Failure == S.Failure, Self.Output == S.Input
}

extension Publisher {
  public func subscribe<S: Subscriber>(_ subscriber: S)
    where Self.Failure == S.Failure, Self.Output == S.Input
  {
    receive(subscriber: subscriber)
  }

  public func subscribe<S: Subject>(_ subject: S) -> AnyCancellable
    where Self.Failure == S.Failure, Self.Output == S.Output
  {
    let inner = _SubjectSubscriber(subject: subject)
    receive(subscriber: inner)
    return AnyCancellable(inner)
  }

  public func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> {
    return AnyPublisher(self)
  }
}

/* --- Type-Erased Subscriber & Publisher --- */

@usableFromInline
internal class AnySubscriberBase<Input, Failure: Error> {
  internal init() {}
}

private final class _EmptySubscriberBox<Input, Failure: Error>: AnySubscriberBase<Input, Failure> {}

@frozen
public struct AnySubscriber<Input, Failure: Error>: Subscriber {
  @usableFromInline
  internal let box: AnySubscriberBase<Input, Failure>
  @usableFromInline
  internal let _receiveSubscription: (Subscription) -> Void
  @usableFromInline
  internal let _receiveValue: (Input) -> Subscribers.Demand
  @usableFromInline
  internal let _receiveCompletion: (Subscribers.Completion<Failure>) -> Void
  public let combineIdentifier: CombineIdentifier

  public init<S: Subscriber>(_ s: S) where S.Input == Input, S.Failure == Failure {
    self.box = _EmptySubscriberBox<Input, Failure>()
    self._receiveSubscription = s.receive(subscription:)
    self._receiveValue = s.receive(_:)
    self._receiveCompletion = s.receive(completion:)
    self.combineIdentifier = s.combineIdentifier
  }

  public init<S: Subject>(_ s: S) where S.Output == Input, S.Failure == Failure {
    self.box = _EmptySubscriberBox<Input, Failure>()
    self._receiveSubscription = s.send(subscription:)
    self._receiveValue = { value in
      s.send(value)
      return .unlimited
    }
    self._receiveCompletion = s.send(completion:)
    self.combineIdentifier = CombineIdentifier(s)
  }

  public init(
    receiveSubscription: ((Subscription) -> Void)? = nil,
    receiveValue: ((Input) -> Subscribers.Demand)? = nil,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil
  ) {
    self.box = _EmptySubscriberBox<Input, Failure>()
    self._receiveSubscription = receiveSubscription ?? { $0.request(.unlimited) }
    self._receiveValue = receiveValue ?? { _ in .none }
    self._receiveCompletion = receiveCompletion ?? { _ in }
    self.combineIdentifier = CombineIdentifier()
  }

  public func receive(subscription: Subscription) {
    _receiveSubscription(subscription)
  }

  public func receive(_ input: Input) -> Subscribers.Demand {
    return _receiveValue(input)
  }

  public func receive(completion: Subscribers.Completion<Failure>) {
    _receiveCompletion(completion)
  }
}

@usableFromInline
internal class PublisherBoxBase<Output, Failure: Error> {
  internal init() {}
  internal func receive(subscriber: AnySubscriber<Output, Failure>) {
    fatalError("abstract PublisherBoxBase.receive(subscriber:)")
  }
}

private final class PublisherBox<Base: Publisher>: PublisherBoxBase<Base.Output, Base.Failure> {
  let base: Base

  init(base: Base) {
    self.base = base
    super.init()
  }

  override func receive(subscriber: AnySubscriber<Base.Output, Base.Failure>) {
    base.receive(subscriber: subscriber)
  }
}

@frozen
public struct AnyPublisher<Output, Failure: Error>: Publisher {
  @usableFromInline
  internal let box: PublisherBoxBase<Output, Failure>

  public init<P: Publisher>(_ publisher: P) where P.Output == Output, P.Failure == Failure {
    if let existing = publisher as? AnyPublisher<Output, Failure> {
      self.box = existing.box
    } else {
      self.box = PublisherBox(base: publisher)
    }
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    box.receive(subscriber: AnySubscriber(subscriber))
  }
}

/* --- Built-In Subscribers: Sink & Assign --- */

extension Subscribers {
  public final class Sink<Input, Failure: Error>: Subscriber, Cancellable {
    public let combineIdentifier = CombineIdentifier()
    private let _lock = _CombineLock()
    private var _subscription: Subscription?
    private var _receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)?
    private var _receiveValue: ((Input) -> Void)?
    private var _cancelled = false

    public var receiveCompletion: (Subscribers.Completion<Failure>) -> Void {
      return _lock.withLock { _receiveCompletion ?? { _ in } }
    }

    public var receiveValue: (Input) -> Void {
      return _lock.withLock { _receiveValue ?? { _ in } }
    }

    public init(
      receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void,
      receiveValue: @escaping (Input) -> Void
    ) {
      self._receiveCompletion = receiveCompletion
      self._receiveValue = receiveValue
    }

    public func receive(subscription: Subscription) {
      let shouldCancel: Bool = _lock.withLock {
        if _cancelled || _subscription != nil {
          return true
        }
        _subscription = subscription
        return false
      }
      if shouldCancel {
        subscription.cancel()
      } else {
        subscription.request(.unlimited)
      }
    }

    public func receive(_ value: Input) -> Subscribers.Demand {
      let handler: ((Input) -> Void)? = _lock.withLock {
        if _cancelled { return nil }
        return _receiveValue
      }
      handler?(value)
      return .none
    }

    public func receive(completion: Subscribers.Completion<Failure>) {
      let dropped: (Subscription?, ((Subscribers.Completion<Failure>) -> Void)?, ((Input) -> Void)?) = _lock.withLock {
        if _cancelled { return (nil, nil, nil) }
        _cancelled = true
        let sub = _subscription
        let fn = _receiveCompletion
        let val = _receiveValue
        _subscription = nil
        _receiveCompletion = nil
        _receiveValue = nil
        return (sub, fn, val)
      }
      _ = dropped.0
      _ = dropped.2
      dropped.1?(completion)
    }

    public func cancel() {
      let dropped: (Subscription?, ((Subscribers.Completion<Failure>) -> Void)?, ((Input) -> Void)?) = _lock.withLock {
        if _cancelled { return (nil, nil, nil) }
        _cancelled = true
        let s = _subscription
        let c = _receiveCompletion
        let v = _receiveValue
        _subscription = nil
        _receiveCompletion = nil
        _receiveValue = nil
        return (s, c, v)
      }
      _ = dropped.1
      _ = dropped.2
      dropped.0?.cancel()
    }
  }

  public final class Assign<Root, Input>: Subscriber, Cancellable {
    public typealias Failure = Never
    public let combineIdentifier = CombineIdentifier()
    private let _lock = _CombineLock()
    private var _object: Root?
    public let keyPath: ReferenceWritableKeyPath<Root, Input>
    private var _subscription: Subscription?
    private var _cancelled = false

    public var object: Root? {
      return _lock.withLock { _object }
    }

    public init(object: Root, keyPath: ReferenceWritableKeyPath<Root, Input>) {
      self._object = object
      self.keyPath = keyPath
    }

    public func receive(subscription: Subscription) {
      let shouldCancel: Bool = _lock.withLock {
        if _cancelled || _subscription != nil {
          return true
        }
        _subscription = subscription
        return false
      }
      if shouldCancel {
        subscription.cancel()
      } else {
        subscription.request(.unlimited)
      }
    }

    public func receive(_ value: Input) -> Subscribers.Demand {
      let target: Root? = _lock.withLock {
        if _cancelled { return nil }
        return _object
      }
      if let obj = target {
        obj[keyPath: keyPath] = value
      }
      return .none
    }

    public func receive(completion: Subscribers.Completion<Never>) {
      let dropped: (Subscription?, Root?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        _cancelled = true
        let s = _subscription
        let o = _object
        _subscription = nil
        _object = nil
        return (s, o)
      }
      _ = dropped
    }

    public func cancel() {
      let dropped: (Subscription?, Root?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        _cancelled = true
        let s = _subscription
        let o = _object
        _subscription = nil
        _object = nil
        return (s, o)
      }
      dropped.0?.cancel()
      _ = dropped.1
    }
  }
}

extension Publisher {
  public func sink(
    receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void,
    receiveValue: @escaping (Output) -> Void
  ) -> AnyCancellable {
    let s = Subscribers.Sink<Output, Failure>(
      receiveCompletion: receiveCompletion,
      receiveValue: receiveValue
    )
    subscribe(s)
    return AnyCancellable(s)
  }
}

extension Publisher where Failure == Never {
  public func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
    let s = Subscribers.Sink<Output, Never>(
      receiveCompletion: { _ in },
      receiveValue: receiveValue
    )
    subscribe(s)
    return AnyCancellable(s)
  }

  public func assign<Root>(
    to keyPath: ReferenceWritableKeyPath<Root, Output>,
    on object: Root
  ) -> AnyCancellable {
    let s = Subscribers.Assign(object: object, keyPath: keyPath)
    subscribe(s)
    return AnyCancellable(s)
  }

  public func assign(to published: inout Published<Output>.Publisher) {
    let box = published._box
    var tokenID: ObjectIdentifier?
    let sub = Subscribers.Sink<Output, Never>(
      receiveCompletion: { [weak box] _ in
        if let tid = tokenID {
          box?.clearAssignedIfMatches(tid)
        }
      },
      receiveValue: { [weak box] val in
        box?.sendWithWillChange(val)
      }
    )
    let cancellable = AnyCancellable(sub)
    tokenID = ObjectIdentifier(cancellable)
    box.setAssigned(cancellable)
    subscribe(sub)
  }
}

/* --- Subject, PassthroughSubject, CurrentValueSubject --- */

public protocol Subject<Output, Failure>: AnyObject, Publisher {
  func send(_ value: Output)
  func send(completion: Subscribers.Completion<Failure>)
  func send(subscription: Subscription)
}

extension Subject where Output == Void {
  public func send() {
    send(())
  }
}

private final class _SubjectSubscriber<S: Subject>: Subscriber, Cancellable {
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _subject: S?
  private var _subscription: Subscription?

  init(subject: S) {
    self._subject = subject
  }

  func receive(subscription: Subscription) {
    let target: S? = _lock.withLock {
      guard _subscription == nil, let subj = _subject else { return nil }
      _subscription = subscription
      return subj
    }
    if let subj = target {
      subj.send(subscription: subscription)
      subscription.request(.unlimited)
    } else {
      subscription.cancel()
    }
  }

  func receive(_ input: S.Output) -> Subscribers.Demand {
    let subj = _lock.withLock { _subject }
    subj?.send(input)
    return .none
  }

  func receive(completion: Subscribers.Completion<S.Failure>) {
    let dropped: (S?, Subscription?) = _lock.withLock {
      let s = _subject
      let sub = _subscription
      _subject = nil
      _subscription = nil
      return (s, sub)
    }
    _ = dropped.1
    dropped.0?.send(completion: completion)
  }

  func cancel() {
    let dropped: (Subscription?, S?) = _lock.withLock {
      let s = _subscription
      let subj = _subject
      _subscription = nil
      _subject = nil
      return (s, subj)
    }
    dropped.0?.cancel()
    _ = dropped.1
  }
}

internal final class _SubjectConduit<Output, Failure: Error>: Subscription {
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: AnySubscriber<Output, Failure>?
  private var _demand: Subscribers.Demand = .none
  private var _pendingInitial: Output?
  private var _hasInitial: Bool = false
  private var _onCancel: ((CombineIdentifier) -> Void)?

  init<S: Subscriber>(
    downstream: S,
    initialValue: Output? = nil,
    hasInitial: Bool = false,
    onCancel: @escaping (CombineIdentifier) -> Void
  ) where S.Input == Output, S.Failure == Failure {
    self._downstream = AnySubscriber(downstream)
    self._pendingInitial = initialValue
    self._hasInitial = hasInitial
    self._onCancel = onCancel
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    var deliverInitial: (AnySubscriber<Output, Failure>, Output)?
    _lock.withLock {
      guard let ds = _downstream else { return }
      _demand += demand
      if _hasInitial, let initVal = _pendingInitial, _demand > 0 {
        _hasInitial = false
        _pendingInitial = nil
        _demand -= 1
        deliverInitial = (ds, initVal)
      }
    }
    if let (ds, initVal) = deliverInitial {
      let more = ds.receive(initVal)
      if more > 0 {
        _lock.withLock {
          if _downstream != nil {
            _demand += more
          }
        }
      }
    }
  }

  func deliver(_ value: Output) {
    var droppedInit: Output?
    let target: AnySubscriber<Output, Failure>? = _lock.withLock {
      guard let ds = _downstream else { return nil }
      if _hasInitial {
        droppedInit = _pendingInitial
        _pendingInitial = value
        return nil
      }
      guard _demand > 0 else { return nil }
      _demand -= 1
      return ds
    }
    _ = droppedInit
    if let ds = target {
      let more = ds.receive(value)
      if more > 0 {
        _lock.withLock {
          if _downstream != nil {
            _demand += more
          }
        }
      }
    }
  }

  func deliver(completion: Subscribers.Completion<Failure>) {
    let dropped: (AnySubscriber<Output, Failure>?, Output?, ((CombineIdentifier) -> Void)?) = _lock.withLock {
      let ds = _downstream
      let initVal = _pendingInitial
      let cb = _onCancel
      _downstream = nil
      _pendingInitial = nil
      _hasInitial = false
      _onCancel = nil
      return (ds, initVal, cb)
    }
    _ = dropped.1
    _ = dropped.2
    dropped.0?.receive(completion: completion)
  }

  func cancel() {
    let dropped: (AnySubscriber<Output, Failure>?, Output?, ((CombineIdentifier) -> Void)?) = _lock.withLock {
      let ds = _downstream
      let initVal = _pendingInitial
      let c = _onCancel
      _downstream = nil
      _pendingInitial = nil
      _hasInitial = false
      _onCancel = nil
      return (ds, initVal, c)
    }
    _ = dropped.0
    _ = dropped.1
    dropped.2?(combineIdentifier)
  }
}

public final class PassthroughSubject<Output, Failure: Error>: Subject {
  private let _lock = _CombineLock()
  private var _conduits: [CombineIdentifier: _SubjectConduit<Output, Failure>] = [:]
  private var _completion: Subscribers.Completion<Failure>?
  private var _upstreamSubscriptions: [Subscription] = []

  public init() {}

  public func send(subscription: Subscription) {
    let shouldCancel: Bool = _lock.withLock {
      if _completion != nil {
        return true
      }
      _upstreamSubscriptions.append(subscription)
      return false
    }
    if shouldCancel {
      subscription.cancel()
    } else {
      subscription.request(.unlimited)
    }
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    let (completed, conduit): (Subscribers.Completion<Failure>?, _SubjectConduit<Output, Failure>?) = _lock.withLock {
      if let comp = _completion {
        return (comp, nil)
      }
      let c = _SubjectConduit(downstream: subscriber) { [weak self] cid in
        self?._removeConduit(cid)
      }
      _conduits[c.combineIdentifier] = c
      return (nil, c)
    }
    if let comp = completed {
      subscriber.receive(subscription: Subscriptions.empty)
      subscriber.receive(completion: comp)
    } else if let c = conduit {
      subscriber.receive(subscription: c)
    }
  }

  public func send(_ input: Output) {
    let snapshot: [_SubjectConduit<Output, Failure>] = _lock.withLock {
      if _completion != nil { return [] }
      return Array(_conduits.values)
    }
    for conduit in snapshot {
      conduit.deliver(input)
    }
  }

  public func send(completion: Subscribers.Completion<Failure>) {
    let (snapshot, upstreams): ([_SubjectConduit<Output, Failure>], [Subscription]) = _lock.withLock {
      if _completion != nil { return ([], []) }
      _completion = completion
      let list = Array(_conduits.values)
      _conduits.removeAll()
      let subs = _upstreamSubscriptions
      _upstreamSubscriptions.removeAll()
      return (list, subs)
    }
    for sub in upstreams {
      sub.cancel()
    }
    for conduit in snapshot {
      conduit.deliver(completion: completion)
    }
  }

  private func _removeConduit(_ id: CombineIdentifier) {
    let removed = _lock.withLock {
      _conduits.removeValue(forKey: id)
    }
    _ = removed
  }
}

public final class CurrentValueSubject<Output, Failure: Error>: Subject {
  private let _lock = _CombineLock()
  private var _value: Output
  private var _conduits: [CombineIdentifier: _SubjectConduit<Output, Failure>] = [:]
  private var _completion: Subscribers.Completion<Failure>?
  private var _upstreamSubscriptions: [Subscription] = []

  public var value: Output {
    get {
      return _lock.withLock { _value }
    }
    set {
      send(newValue)
    }
  }

  public init(_ value: Output) {
    self._value = value
  }

  public func send(subscription: Subscription) {
    let shouldCancel: Bool = _lock.withLock {
      if _completion != nil {
        return true
      }
      _upstreamSubscriptions.append(subscription)
      return false
    }
    if shouldCancel {
      subscription.cancel()
    } else {
      subscription.request(.unlimited)
    }
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    let (completed, conduit): (Subscribers.Completion<Failure>?, _SubjectConduit<Output, Failure>?) = _lock.withLock {
      if let comp = _completion {
        return (comp, nil)
      }
      let c = _SubjectConduit(
        downstream: subscriber,
        initialValue: _value,
        hasInitial: true
      ) { [weak self] cid in
        self?._removeConduit(cid)
      }
      _conduits[c.combineIdentifier] = c
      return (nil, c)
    }
    if let comp = completed {
      subscriber.receive(subscription: Subscriptions.empty)
      subscriber.receive(completion: comp)
    } else if let c = conduit {
      subscriber.receive(subscription: c)
    }
  }

  public func send(_ input: Output) {
    let (oldVal, snapshot): (Output?, [_SubjectConduit<Output, Failure>]) = _lock.withLock {
      if _completion != nil { return (nil, []) }
      let prev = _value
      _value = input
      return (prev, Array(_conduits.values))
    }
    _ = oldVal
    for conduit in snapshot {
      conduit.deliver(input)
    }
  }

  public func send(completion: Subscribers.Completion<Failure>) {
    let (snapshot, upstreams): ([_SubjectConduit<Output, Failure>], [Subscription]) = _lock.withLock {
      if _completion != nil { return ([], []) }
      _completion = completion
      let list = Array(_conduits.values)
      _conduits.removeAll()
      let subs = _upstreamSubscriptions
      _upstreamSubscriptions.removeAll()
      return (list, subs)
    }
    for sub in upstreams {
      sub.cancel()
    }
    for conduit in snapshot {
      conduit.deliver(completion: completion)
    }
  }

  private func _removeConduit(_ id: CombineIdentifier) {
    let removed = _lock.withLock {
      _conduits.removeValue(forKey: id)
    }
    _ = removed
  }
}

/* --- ConnectablePublisher --- */

public protocol ConnectablePublisher: Publisher {
  func connect() -> Cancellable
}

/* --- Scheduler & SchedulerTimeIntervalConvertible --- */

public protocol SchedulerTimeIntervalConvertible {
  static func seconds(_ s: Int) -> Self
  static func seconds(_ s: Double) -> Self
  static func milliseconds(_ ms: Int) -> Self
  static func microseconds(_ us: Int) -> Self
  static func nanoseconds(_ ns: Int) -> Self
}

public protocol Scheduler<SchedulerTimeType> {
  associatedtype SchedulerTimeType: Strideable
    where Self.SchedulerTimeType.Stride: SchedulerTimeIntervalConvertible
  associatedtype SchedulerOptions

  var now: SchedulerTimeType { get }
  var minimumTolerance: SchedulerTimeType.Stride { get }

  func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void)
  func schedule(
    after date: SchedulerTimeType,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  )
  func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    tolerance: SchedulerTimeType.Stride,
    options: SchedulerOptions?,
    _ action: @escaping () -> Void
  ) -> Cancellable
}

extension Scheduler {
  public func schedule(_ action: @escaping () -> Void) {
    schedule(options: nil, action)
  }

  public func schedule(after date: SchedulerTimeType, _ action: @escaping () -> Void) {
    schedule(after: date, tolerance: minimumTolerance, options: nil, action)
  }

  public func schedule(
    after date: SchedulerTimeType,
    tolerance: SchedulerTimeType.Stride,
    _ action: @escaping () -> Void
  ) {
    schedule(after: date, tolerance: tolerance, options: nil, action)
  }

  public func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    tolerance: SchedulerTimeType.Stride,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    return schedule(after: date, interval: interval, tolerance: tolerance, options: nil, action)
  }

  public func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    return schedule(after: date, interval: interval, tolerance: minimumTolerance, options: nil, action)
  }
}

public struct ImmediateScheduler: Scheduler {
  public struct SchedulerTimeType: Strideable {
    public struct Stride: ExpressibleByFloatLiteral, Comparable, SignedNumeric,
      SchedulerTimeIntervalConvertible
    {
      public var magnitude: Int
      public init(_ value: Int) { self.magnitude = value }
      public init(integerLiteral value: Int) { self.magnitude = value }
      public init(floatLiteral value: Double) { self.magnitude = Int(value) }
      public init?<T: BinaryInteger>(exactly source: T) {
        guard let v = Int(exactly: source) else { return nil }
        self.magnitude = v
      }
      public static func seconds(_ s: Int) -> Stride { return Stride(0) }
      public static func seconds(_ s: Double) -> Stride { return Stride(0) }
      public static func milliseconds(_ ms: Int) -> Stride { return Stride(0) }
      public static func microseconds(_ us: Int) -> Stride { return Stride(0) }
      public static func nanoseconds(_ ns: Int) -> Stride { return Stride(0) }
      public static func < (lhs: Stride, rhs: Stride) -> Bool { return lhs.magnitude < rhs.magnitude }
      public static func + (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.magnitude + rhs.magnitude) }
      public static func - (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.magnitude - rhs.magnitude) }
      public static func * (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.magnitude * rhs.magnitude) }
      public static func *= (lhs: inout Stride, rhs: Stride) { lhs = lhs * rhs }
    }

    public init() {}
    public func distance(to other: SchedulerTimeType) -> Stride { return Stride(0) }
    public func advanced(by n: Stride) -> SchedulerTimeType { return self }
  }

  public typealias SchedulerOptions = Never

  public static let shared = ImmediateScheduler()
  public var now: SchedulerTimeType { return SchedulerTimeType() }
  public var minimumTolerance: SchedulerTimeType.Stride { return SchedulerTimeType.Stride(0) }

  private init() {}

  public func schedule(options: Never?, _ action: @escaping () -> Void) {
    action()
  }

  public func schedule(
    after date: SchedulerTimeType,
    tolerance: SchedulerTimeType.Stride,
    options: Never?,
    _ action: @escaping () -> Void
  ) {
    action()
  }

  public func schedule(
    after date: SchedulerTimeType,
    interval: SchedulerTimeType.Stride,
    tolerance: SchedulerTimeType.Stride,
    options: Never?,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    action()
    return AnyCancellable {}
  }
}

/* --- ObservableObject, ObservableObjectPublisher, @Published --- */

public final class ObservableObjectPublisher: Publisher {
  public typealias Output = Void
  public typealias Failure = Never

  private let _lock = _CombineLock()
  private var _conduits: [CombineIdentifier: _SubjectConduit<Void, Never>] = [:]

  public init() {}

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Void, S.Failure == Never
  {
    let conduit: _SubjectConduit<Void, Never> = _lock.withLock {
      let c = _SubjectConduit<Void, Never>(downstream: subscriber) { [weak self] cid in
        self?._removeConduit(cid)
      }
      _conduits[c.combineIdentifier] = c
      return c
    }
    subscriber.receive(subscription: conduit)
  }

  public func send() {
    let snapshot: [_SubjectConduit<Void, Never>] = _lock.withLock {
      return Array(_conduits.values)
    }
    for conduit in snapshot {
      conduit.deliver(())
    }
  }

  private func _removeConduit(_ id: CombineIdentifier) {
    let removed = _lock.withLock {
      _conduits.removeValue(forKey: id)
    }
    _ = removed
  }
}

private final class _WeakObsEntry {
  weak var owner: AnyObject?
  let publisher: ObservableObjectPublisher

  init(owner: AnyObject, publisher: ObservableObjectPublisher) {
    self.owner = owner
    self.publisher = publisher
  }
}

private protocol _PublishedWillChangeBindable {
  func _bindObjectWillChange(_ publisher: ObservableObjectPublisher)
}

private func _bindPublishedFields(of object: AnyObject, to publisher: ObservableObjectPublisher) {
  var mirror: Mirror? = Mirror(reflecting: object)
  while let m = mirror {
    for child in m.children {
      if let bindable = child.value as? _PublishedWillChangeBindable {
        bindable._bindObjectWillChange(publisher)
      }
    }
    mirror = m.superclassMirror
  }
}

private func _findCustomWillChangePublisher(of object: AnyObject) -> ObservableObjectPublisher? {
  var mirror: Mirror? = Mirror(reflecting: object)
  while let m = mirror {
    for child in m.children {
      if child.label == "objectWillChange", let pub = child.value as? ObservableObjectPublisher {
        return pub
      }
    }
    mirror = m.superclassMirror
  }
  return nil
}

private final class _ObservableRegistry: @unchecked Sendable {
  static let shared = _ObservableRegistry()
  private let _lock = _CombineLock()
  private var _entries: [ObjectIdentifier: _WeakObsEntry] = [:]
  private var _opsSincePrune: Int = 0

  func publisher(for object: AnyObject) -> ObservableObjectPublisher {
    let key = ObjectIdentifier(object)
    let (pub, created, pruned): (ObservableObjectPublisher, Bool, [_WeakObsEntry]) = _lock.withLock {
      if let existing = _entries[key], existing.owner === object {
        return (existing.publisher, false, [])
      }
      let p = ObservableObjectPublisher()
      let old = _entries.updateValue(_WeakObsEntry(owner: object, publisher: p), forKey: key)
      var dead: [_WeakObsEntry] = []
      if let o = old { dead.append(o) }
      _opsSincePrune += 1
      if _opsSincePrune >= 64 {
        _opsSincePrune = 0
        var kept: [ObjectIdentifier: _WeakObsEntry] = [:]
        kept.reserveCapacity(_entries.count)
        for (k, v) in _entries {
          if v.owner != nil {
            kept[k] = v
          } else {
            dead.append(v)
          }
        }
        _entries = kept
      }
      return (p, true, dead)
    }
    _ = pruned
    if created {
      _bindPublishedFields(of: object, to: pub)
    }
    return pub
  }

  func existingPublisher(for object: AnyObject) -> ObservableObjectPublisher? {
    let key = ObjectIdentifier(object)
    return _lock.withLock {
      if let existing = _entries[key], existing.owner === object {
        return existing.publisher
      }
      return nil
    }
  }
}

public protocol ObservableObject: AnyObject {
  associatedtype ObjectWillChangePublisher: Publisher = ObservableObjectPublisher
    where Self.ObjectWillChangePublisher.Failure == Never

  var objectWillChange: Self.ObjectWillChangePublisher { get }
}

extension ObservableObject where Self.ObjectWillChangePublisher == ObservableObjectPublisher {
  public var objectWillChange: ObservableObjectPublisher {
    return _ObservableRegistry.shared.publisher(for: self)
  }
}

private func _fireObjectWillChange<T: ObservableObject>(_ obj: T, box: AnyObject?) {
  if T.ObjectWillChangePublisher.self == ObservableObjectPublisher.self {
    if let existing = _ObservableRegistry.shared.existingPublisher(for: obj) {
      existing.send()
      return
    }
    if let custom = _findCustomWillChangePublisher(of: obj) {
      if let bindable = box as? _PublishedWillChangeBindable {
        bindable._bindObjectWillChange(custom)
      }
      custom.send()
    }
  } else if let custom = obj.objectWillChange as? ObservableObjectPublisher {
    custom.send()
  }
}

internal final class _PublishedBox<Value>: _PublishedWillChangeBindable, @unchecked Sendable {
  private let _lock = _CombineLock()
  private var _value: Value
  private var _conduits: [CombineIdentifier: _SubjectConduit<Value, Never>] = [:]
  private var _assigned: AnyCancellable?
  private weak var _willChange: ObservableObjectPublisher?
  private var _checkedCustomWillChange: Bool = false

  init(_ value: Value) {
    self._value = value
  }

  deinit {
    let old = _lock.withLock { () -> AnyCancellable? in
      let a = _assigned
      _assigned = nil
      return a
    }
    old?.cancel()
  }

  var value: Value {
    return _lock.withLock { _value }
  }

  func _bindObjectWillChange(_ publisher: ObservableObjectPublisher) {
    _lock.withLock {
      _willChange = publisher
      _checkedCustomWillChange = true
    }
  }

  func fireWillChangeIfNeeded<T: ObservableObject>(for object: T) {
    let (bound, checked): (ObservableObjectPublisher?, Bool) = _lock.withLock {
      return (_willChange, _checkedCustomWillChange)
    }
    if let pub = bound {
      pub.send()
      return
    }
    if let existing = _ObservableRegistry.shared.existingPublisher(for: object) {
      _lock.withLock {
        _willChange = existing
        _checkedCustomWillChange = true
      }
      existing.send()
      return
    }
    if !checked {
      _lock.withLock { _checkedCustomWillChange = true }
      _fireObjectWillChange(object, box: self)
    }
  }

  func setAssigned(_ cancellable: AnyCancellable?) {
    let old: AnyCancellable? = _lock.withLock {
      let prev = _assigned
      _assigned = cancellable
      return prev
    }
    old?.cancel()
  }

  func clearAssignedIfMatches(_ id: ObjectIdentifier) {
    let old: AnyCancellable? = _lock.withLock {
      guard let cur = _assigned, ObjectIdentifier(cur) == id else { return nil }
      _assigned = nil
      return cur
    }
    _ = old
  }

  func sendWithWillChange(_ newValue: Value) {
    let pub: ObservableObjectPublisher? = _lock.withLock { _willChange }
    pub?.send()
    send(newValue)
  }

  func send(_ newValue: Value) {
    let (oldVal, snapshot): (Value, [_SubjectConduit<Value, Never>]) = _lock.withLock {
      let prev = _value
      _value = newValue
      return (prev, Array(_conduits.values))
    }
    _ = oldVal
    for conduit in snapshot {
      conduit.deliver(newValue)
    }
  }

  func receive<S: Subscriber>(subscriber: S)
    where S.Input == Value, S.Failure == Never
  {
    let conduit: _SubjectConduit<Value, Never> = _lock.withLock {
      let c = _SubjectConduit<Value, Never>(
        downstream: subscriber,
        initialValue: _value,
        hasInitial: true
      ) { [weak self] cid in
        self?._removeConduit(cid)
      }
      _conduits[c.combineIdentifier] = c
      return c
    }
    subscriber.receive(subscription: conduit)
  }

  private func _removeConduit(_ id: CombineIdentifier) {
    let removed = _lock.withLock {
      _conduits.removeValue(forKey: id)
    }
    _ = removed
  }
}

private typealias _CombinePublisherProtocol = Publisher

@propertyWrapper
public struct Published<Value>: _PublishedWillChangeBindable {
  internal var _box: _PublishedBox<Value>

  public init(wrappedValue: Value) {
    self._box = _PublishedBox(wrappedValue)
  }

  internal func _bindObjectWillChange(_ publisher: ObservableObjectPublisher) {
    _box._bindObjectWillChange(publisher)
  }

  public struct Publisher: _CombinePublisherProtocol {
    public typealias Output = Value
    public typealias Failure = Never
    internal let _box: _PublishedBox<Value>

    internal init(box: _PublishedBox<Value>) {
      self._box = box
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Value, S.Failure == Never
    {
      _box.receive(subscriber: subscriber)
    }
  }

  public var projectedValue: Publisher {
    mutating get {
      return Publisher(box: _box)
    }
    set {
      _box = newValue._box
    }
  }

  @available(*, unavailable, message: "@Published is only available on properties of classes")
  public var wrappedValue: Value {
    get { fatalError("@Published wrappedValue accessed directly") }
    set { fatalError("@Published wrappedValue accessed directly") }
  }

  public static subscript<EnclosingSelf: AnyObject>(
    _enclosingInstance object: EnclosingSelf,
    wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
    storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Published<Value>>
  ) -> Value {
    get {
      return object[keyPath: storageKeyPath]._box.value
    }
    set {
      let box = object[keyPath: storageKeyPath]._box
      if let observable = object as? any ObservableObject {
        box.fireWillChangeIfNeeded(for: observable)
      }
      box.send(newValue)
    }
  }
}

extension Published {
  public init(initialValue: Value) {
    self.init(wrappedValue: initialValue)
  }
}
