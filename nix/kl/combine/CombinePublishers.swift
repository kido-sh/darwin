/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Combine.framework publishers, operators, and AsyncPublisher.
 */

public enum Publishers {}

/* --- Top-Level Value / Terminal Publishers: Just, Empty, Fail, Future, Deferred --- */

public struct Just<Output>: Publisher {
  public typealias Failure = Never
  public let output: Output

  public init(_ output: Output) {
    self.output = output
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Never
  {
    let sub = _JustSubscription(value: output, downstream: subscriber)
    subscriber.receive(subscription: sub)
  }
}

private final class _JustSubscription<S: Subscriber>: Subscription where S.Failure == Never {
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: S?
  private var _value: S.Input?

  init(value: S.Input, downstream: S) {
    self._value = value
    self._downstream = downstream
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let pair: (S, S.Input)? = _lock.withLock {
      guard let ds = _downstream, let val = _value else { return nil }
      _downstream = nil
      _value = nil
      return (ds, val)
    }
    if let (ds, val) = pair {
      _ = ds.receive(val)
      ds.receive(completion: .finished)
    }
  }

  func cancel() {
    let dropped: (S?, S.Input?) = _lock.withLock {
      let ds = _downstream
      let val = _value
      _downstream = nil
      _value = nil
      return (ds, val)
    }
    _ = dropped
  }
}

public struct Empty<Output, Failure: Error>: Publisher {
  public let completeImmediately: Bool

  public init(completeImmediately: Bool = true) {
    self.completeImmediately = completeImmediately
  }

  public init(
    completeImmediately: Bool = true,
    outputType: Output.Type,
    failureType: Failure.Type
  ) {
    self.completeImmediately = completeImmediately
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    subscriber.receive(subscription: Subscriptions.empty)
    if completeImmediately {
      subscriber.receive(completion: .finished)
    }
  }
}

public struct Fail<Output, Failure: Error>: Publisher {
  public let error: Failure

  public init(error: Failure) {
    self.error = error
  }

  public init(outputType: Output.Type, failure: Failure) {
    self.error = failure
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    subscriber.receive(subscription: Subscriptions.empty)
    subscriber.receive(completion: .failure(error))
  }
}

private final class _FutureConduit<Output, Failure: Error>: Subscription {
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: AnySubscriber<Output, Failure>?
  private var _demand: Subscribers.Demand = .none
  private var _pendingResult: Result<Output, Failure>?
  private var _onCancel: ((CombineIdentifier) -> Void)?

  init<S: Subscriber>(
    downstream: S,
    onCancel: @escaping (CombineIdentifier) -> Void
  ) where S.Input == Output, S.Failure == Failure {
    self._downstream = AnySubscriber(downstream)
    self._onCancel = onCancel
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let toDeliver: (AnySubscriber<Output, Failure>, Result<Output, Failure>, ((CombineIdentifier) -> Void)?)? = _lock.withLock {
      guard let ds = _downstream else { return nil }
      _demand += demand
      if let res = _pendingResult {
        _downstream = nil
        _pendingResult = nil
        let cb = _onCancel
        _onCancel = nil
        return (ds, res, cb)
      }
      return nil
    }
    if let (ds, res, cb) = toDeliver {
      _ = cb
      switch res {
      case .success(let val):
        _ = ds.receive(val)
        ds.receive(completion: .finished)
      case .failure(let err):
        ds.receive(completion: .failure(err))
      }
    }
  }

  func fulfill(_ result: Result<Output, Failure>) {
    let toDeliver: (AnySubscriber<Output, Failure>, Result<Output, Failure>, ((CombineIdentifier) -> Void)?)? = _lock.withLock {
      guard let ds = _downstream else { return nil }
      switch result {
      case .failure:
        _downstream = nil
        _pendingResult = nil
        let cb = _onCancel
        _onCancel = nil
        return (ds, result, cb)
      case .success:
        if _demand > 0 {
          _downstream = nil
          _pendingResult = nil
          let cb = _onCancel
          _onCancel = nil
          return (ds, result, cb)
        }
        _pendingResult = result
        return nil
      }
    }
    if let (ds, res, cb) = toDeliver {
      _ = cb
      switch res {
      case .success(let val):
        _ = ds.receive(val)
        ds.receive(completion: .finished)
      case .failure(let err):
        ds.receive(completion: .failure(err))
      }
    }
  }

  func cancel() {
    let dropped: (AnySubscriber<Output, Failure>?, Result<Output, Failure>?, ((CombineIdentifier) -> Void)?) = _lock.withLock {
      let ds = _downstream
      let res = _pendingResult
      let cb = _onCancel
      _downstream = nil
      _pendingResult = nil
      _onCancel = nil
      return (ds, res, cb)
    }
    _ = dropped.0
    _ = dropped.1
    dropped.2?(combineIdentifier)
  }
}

public final class Future<Output, Failure: Error>: Publisher {
  public typealias Promise = (Result<Output, Failure>) -> Void

  private let _lock = _CombineLock()
  private var _result: Result<Output, Failure>?
  private var _conduits: [CombineIdentifier: _FutureConduit<Output, Failure>] = [:]

  public init(_ attemptToFulfill: @escaping (@escaping Promise) -> Void) {
    /* Retain Future until the promise is fulfilled once (matches Apple Combine). */
    var retained: Future<Output, Failure>? = self
    let guardLock = _CombineLock()
    attemptToFulfill { result in
      let target: Future<Output, Failure>? = guardLock.withLock {
        let cur = retained
        retained = nil
        return cur
      }
      target?._fulfill(result)
    }
  }

  private func _fulfill(_ result: Result<Output, Failure>) {
    let conduits: [_FutureConduit<Output, Failure>] = _lock.withLock {
      if _result != nil { return [] }
      _result = result
      let list = Array(_conduits.values)
      _conduits.removeAll()
      return list
    }
    for c in conduits {
      c.fulfill(result)
    }
  }

  private func _removeConduit(_ cid: CombineIdentifier) {
    let removed = _lock.withLock {
      _conduits.removeValue(forKey: cid)
    }
    _ = removed
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    let (ready, conduit): (Result<Output, Failure>?, _FutureConduit<Output, Failure>?) = _lock.withLock {
      if let res = _result {
        return (res, nil)
      }
      let c = _FutureConduit(downstream: subscriber) { [weak self] cid in
        self?._removeConduit(cid)
      }
      _conduits[c.combineIdentifier] = c
      return (nil, c)
    }
    if let res = ready {
      switch res {
      case .success(let val):
        let sub = _FutureSuccessSub(value: val, downstream: subscriber)
        subscriber.receive(subscription: sub)
      case .failure(let err):
        subscriber.receive(subscription: Subscriptions.empty)
        subscriber.receive(completion: .failure(err))
      }
    } else if let c = conduit {
      subscriber.receive(subscription: c)
    }
  }
}

private final class _FutureSuccessSub<S: Subscriber>: Subscription {
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: S?
  private var _value: S.Input?

  init(value: S.Input, downstream: S) {
    self._value = value
    self._downstream = downstream
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let pair: (S, S.Input)? = _lock.withLock {
      guard let ds = _downstream, let val = _value else { return nil }
      _downstream = nil
      _value = nil
      return (ds, val)
    }
    if let (ds, val) = pair {
      _ = ds.receive(val)
      ds.receive(completion: .finished)
    }
  }

  func cancel() {
    let dropped: (S?, S.Input?) = _lock.withLock {
      let ds = _downstream
      let val = _value
      _downstream = nil
      _value = nil
      return (ds, val)
    }
    _ = dropped
  }
}

public struct Deferred<DeferredPublisher: Publisher>: Publisher {
  public typealias Output = DeferredPublisher.Output
  public typealias Failure = DeferredPublisher.Failure

  public let createPublisher: () -> DeferredPublisher

  public init(createPublisher: @escaping () -> DeferredPublisher) {
    self.createPublisher = createPublisher
  }

  public func receive<S: Subscriber>(subscriber: S)
    where S.Input == Output, S.Failure == Failure
  {
    createPublisher().receive(subscriber: subscriber)
  }
}

/* --- Publishers.Sequence --- */

extension Publishers {
  public struct Sequence<Elements: Swift.Sequence, Failure: Error>: Publisher {
    public typealias Output = Elements.Element
    public let sequence: Elements

    public init(sequence: Elements) {
      self.sequence = sequence
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Elements.Element, S.Failure == Failure
    {
      let sub = _SequenceSubscription(sequence: sequence, downstream: subscriber)
      subscriber.receive(subscription: sub)
    }
  }
}

private final class _SequenceSubscription<Elements: Swift.Sequence, S: Subscriber>: Subscription
  where S.Input == Elements.Element
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _iterator: Elements.Iterator
  private var _downstream: S?
  private var _demand: Subscribers.Demand = .none
  private var _delivering = false

  init(sequence: Elements, downstream: S) {
    self._iterator = sequence.makeIterator()
    self._downstream = downstream
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let shouldStart: Bool = _lock.withLock {
      guard _downstream != nil else { return false }
      _demand += demand
      if _delivering { return false }
      _delivering = true
      return true
    }
    guard shouldStart else { return }

    while true {
      let (ds, elem, finished): (S?, Elements.Element?, Bool) = _lock.withLock {
        guard let d = _downstream, _demand > 0 else {
          _delivering = false
          return (nil, nil, false)
        }
        if let e = _iterator.next() {
          _demand -= 1
          return (d, e, false)
        }
        _downstream = nil
        _delivering = false
        return (d, nil, true)
      }
      if let d = ds, let e = elem {
        let more = d.receive(e)
        if more > 0 {
          _lock.withLock {
            if _downstream != nil {
              _demand += more
            }
          }
        }
      } else if let d = ds, finished {
        d.receive(completion: .finished)
        return
      } else {
        return
      }
    }
  }

  func cancel() {
    let dropped: S? = _lock.withLock {
      let d = _downstream
      _downstream = nil
      return d
    }
    _ = dropped
  }
}

extension Swift.Sequence {
  public var publisher: Publishers.Sequence<Self, Never> {
    return Publishers.Sequence(sequence: self)
  }
}

/* --- Publishers.Map & Publishers.MapKeyPath & Publishers.CompactMap --- */

extension Publishers {
  public struct Map<Upstream: Publisher, Output>: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let transform: (Upstream.Output) -> Output

    public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output) {
      self.upstream = upstream
      self.transform = transform
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _MapSubscriber(downstream: subscriber, transform: transform)
      upstream.receive(subscriber: inner)
    }
  }

  public struct MapKeyPath<Upstream: Publisher, Output>: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let keyPath: KeyPath<Upstream.Output, Output>

    public init(upstream: Upstream, keyPath: KeyPath<Upstream.Output, Output>) {
      self.upstream = upstream
      self.keyPath = keyPath
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let kp = keyPath
      let inner = _MapSubscriber(downstream: subscriber) { (value: Upstream.Output) in
        value[keyPath: kp]
      }
      upstream.receive(subscriber: inner)
    }
  }

  public struct CompactMap<Upstream: Publisher, Output>: Publisher {
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let transform: (Upstream.Output) -> Output?

    public init(upstream: Upstream, transform: @escaping (Upstream.Output) -> Output?) {
      self.upstream = upstream
      self.transform = transform
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _CompactMapSubscriber(downstream: subscriber, transform: transform)
      upstream.receive(subscriber: inner)
    }
  }
}

private final class _MapSubscriber<Input, Downstream: Subscriber>: Subscriber {
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _downstream: Downstream
  private let _transform: (Input) -> Downstream.Input

  init(downstream: Downstream, transform: @escaping (Input) -> Downstream.Input) {
    self._downstream = downstream
    self._transform = transform
  }

  func receive(subscription: Subscription) {
    _downstream.receive(subscription: subscription)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    return _downstream.receive(_transform(input))
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _downstream.receive(completion: completion)
  }
}

private final class _CompactMapSubscriber<Input, Downstream: Subscriber>: Subscriber {
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _downstream: Downstream
  private let _transform: (Input) -> Downstream.Input?

  init(downstream: Downstream, transform: @escaping (Input) -> Downstream.Input?) {
    self._downstream = downstream
    self._transform = transform
  }

  func receive(subscription: Subscription) {
    _downstream.receive(subscription: subscription)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    if let mapped = _transform(input) {
      return _downstream.receive(mapped)
    }
    return .max(1)
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _downstream.receive(completion: completion)
  }
}

extension Publisher {
  public func map<T>(_ transform: @escaping (Output) -> T) -> Publishers.Map<Self, T> {
    return Publishers.Map(upstream: self, transform: transform)
  }

  public func map<T>(_ keyPath: KeyPath<Output, T>) -> Publishers.MapKeyPath<Self, T> {
    return Publishers.MapKeyPath(upstream: self, keyPath: keyPath)
  }

  public func compactMap<T>(_ transform: @escaping (Output) -> T?) -> Publishers.CompactMap<Self, T> {
    return Publishers.CompactMap(upstream: self, transform: transform)
  }
}

/* --- Publishers.Filter, Drop, DropWhile, RemoveDuplicates --- */

extension Publishers {
  public struct Filter<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let isIncluded: (Upstream.Output) -> Bool

    public init(upstream: Upstream, isIncluded: @escaping (Upstream.Output) -> Bool) {
      self.upstream = upstream
      self.isIncluded = isIncluded
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _FilterSubscriber(downstream: subscriber, isIncluded: isIncluded)
      upstream.receive(subscriber: inner)
    }
  }

  public struct Drop<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let count: Int

    public init(upstream: Upstream, count: Int) {
      self.upstream = upstream
      self.count = count
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _DropSubscriber(downstream: subscriber, count: count)
      upstream.receive(subscriber: inner)
    }
  }

  public struct DropWhile<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Upstream.Output) -> Bool

    public init(upstream: Upstream, predicate: @escaping (Upstream.Output) -> Bool) {
      self.upstream = upstream
      self.predicate = predicate
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _DropWhileSubscriber(downstream: subscriber, predicate: predicate)
      upstream.receive(subscriber: inner)
    }
  }

  public struct RemoveDuplicates<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let upstream: Upstream
    public let predicate: (Upstream.Output, Upstream.Output) -> Bool

    public init(upstream: Upstream, predicate: @escaping (Upstream.Output, Upstream.Output) -> Bool) {
      self.upstream = upstream
      self.predicate = predicate
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _RemoveDuplicatesSubscriber(downstream: subscriber, predicate: predicate)
      upstream.receive(subscriber: inner)
    }
  }
}

private final class _FilterSubscriber<Downstream: Subscriber>: Subscriber {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _downstream: Downstream
  private let _isIncluded: (Input) -> Bool

  init(downstream: Downstream, isIncluded: @escaping (Input) -> Bool) {
    self._downstream = downstream
    self._isIncluded = isIncluded
  }

  func receive(subscription: Subscription) {
    _downstream.receive(subscription: subscription)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    if _isIncluded(input) {
      return _downstream.receive(input)
    }
    return .max(1)
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _downstream.receive(completion: completion)
  }
}

private final class _DropSubscriber<Downstream: Subscriber>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private var _remaining: Int
  private var _dropRequested = false

  init(downstream: Downstream, count: Int) {
    self._downstream = downstream
    self._remaining = max(0, count)
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard _upstream == nil, let d = _downstream else { return nil }
      _upstream = subscription
      return d
    }
    if let d = ds {
      d.receive(subscription: self)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let (up, extra): (Subscription?, Int) = _lock.withLock {
      guard let u = _upstream else { return (nil, 0) }
      if !_dropRequested {
        _dropRequested = true
        return (u, _remaining)
      }
      return (u, 0)
    }
    if let u = up {
      if demand == .unlimited {
        u.request(.unlimited)
      } else {
        u.request(demand + extra)
      }
    }
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    let ds: Downstream? = _lock.withLock {
      if _remaining > 0 {
        _remaining -= 1
        return nil
      }
      return _downstream
    }
    guard let d = ds else { return .none }
    return d.receive(input)
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    let dropped: (Downstream?, Subscription?) = _lock.withLock {
      let d = _downstream
      let u = _upstream
      _downstream = nil
      _upstream = nil
      return (d, u)
    }
    _ = dropped.1
    dropped.0?.receive(completion: completion)
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?) = _lock.withLock {
      let u = _upstream
      let d = _downstream
      _upstream = nil
      _downstream = nil
      return (u, d)
    }
    dropped.0?.cancel()
    _ = dropped.1
  }
}

private final class _DropWhileSubscriber<Downstream: Subscriber>: Subscriber {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private let _downstream: Downstream
  private let _predicate: (Input) -> Bool
  private var _dropping = true

  init(downstream: Downstream, predicate: @escaping (Input) -> Bool) {
    self._downstream = downstream
    self._predicate = predicate
  }

  func receive(subscription: Subscription) {
    _downstream.receive(subscription: subscription)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    let isDropping = _lock.withLock { _dropping }
    if isDropping {
      if _predicate(input) {
        return .max(1)
      }
      _lock.withLock { _dropping = false }
    }
    return _downstream.receive(input)
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _downstream.receive(completion: completion)
  }
}

private final class _RemoveDuplicatesSubscriber<Downstream: Subscriber>: Subscriber {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private let _downstream: Downstream
  private let _predicate: (Input, Input) -> Bool
  private var _last: Input?

  init(downstream: Downstream, predicate: @escaping (Input, Input) -> Bool) {
    self._downstream = downstream
    self._predicate = predicate
  }

  func receive(subscription: Subscription) {
    _downstream.receive(subscription: subscription)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    let prev = _lock.withLock { _last }
    if let p = prev, _predicate(p, input) {
      return .max(1)
    }
    let oldLast: Input? = _lock.withLock {
      let old = _last
      _last = input
      return old
    }
    _ = oldLast
    return _downstream.receive(input)
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _downstream.receive(completion: completion)
  }
}

extension Publisher {
  public func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.Filter<Self> {
    return Publishers.Filter(upstream: self, isIncluded: isIncluded)
  }

  public func dropFirst(_ count: Int = 1) -> Publishers.Drop<Self> {
    return Publishers.Drop(upstream: self, count: count)
  }

  public func drop(while predicate: @escaping (Output) -> Bool) -> Publishers.DropWhile<Self> {
    return Publishers.DropWhile(upstream: self, predicate: predicate)
  }

  public func removeDuplicates(
    by predicate: @escaping (Output, Output) -> Bool
  ) -> Publishers.RemoveDuplicates<Self> {
    return Publishers.RemoveDuplicates(upstream: self, predicate: predicate)
  }
}

extension Publisher where Output: Equatable {
  public func removeDuplicates() -> Publishers.RemoveDuplicates<Self> {
    return Publishers.RemoveDuplicates(upstream: self, predicate: ==)
  }
}

/* --- Publishers.Concatenate (prepend / append) --- */

extension Publishers {
  public struct Concatenate<Prefix: Publisher, Suffix: Publisher>: Publisher
    where Prefix.Failure == Suffix.Failure, Prefix.Output == Suffix.Output
  {
    public typealias Output = Suffix.Output
    public typealias Failure = Suffix.Failure

    public let prefix: Prefix
    public let suffix: Suffix

    public init(prefix: Prefix, suffix: Suffix) {
      self.prefix = prefix
      self.suffix = suffix
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _ConcatenateInner(downstream: subscriber, suffix: suffix)
      subscriber.receive(subscription: inner)
      inner.startPrefix(prefix)
    }
  }
}

private final class _ConcatenateInner<Suffix: Publisher, Downstream: Subscriber>: Subscription
  where Suffix.Output == Downstream.Input, Suffix.Failure == Downstream.Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _suffix: Suffix?
  private var _activeSub: Subscription?
  private var _demand: Subscribers.Demand = .none
  private var _inSuffix = false
  private var _cancelled = false

  init(downstream: Downstream, suffix: Suffix) {
    self._downstream = downstream
    self._suffix = suffix
  }

  func startPrefix<Prefix: Publisher>(_ prefix: Prefix)
    where Prefix.Output == Downstream.Input, Prefix.Failure == Downstream.Failure
  {
    let sub = AnySubscriber<Downstream.Input, Downstream.Failure>(
      receiveSubscription: { [weak self] s in self?._receiveSub(s, isSuffix: false) },
      receiveValue: { [weak self] v in self?._receiveVal(v) ?? .none },
      receiveCompletion: { [weak self] c in self?._receiveComp(c, isSuffix: false) }
    )
    prefix.receive(subscriber: sub)
  }

  private func _receiveSub(_ subscription: Subscription, isSuffix: Bool) {
    let (shouldCancel, req): (Bool, Subscribers.Demand) = _lock.withLock {
      if _cancelled { return (true, .none) }
      _activeSub = subscription
      if isSuffix { _inSuffix = true }
      return (false, _demand)
    }
    if shouldCancel {
      subscription.cancel()
    } else if req > 0 {
      subscription.request(req)
    }
  }

  private func _receiveVal(_ value: Downstream.Input) -> Subscribers.Demand {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, let d = _downstream else { return nil }
      if _demand > 0 { _demand -= 1 }
      return d
    }
    guard let d = ds else { return .none }
    let more = d.receive(value)
    if more > 0 {
      _lock.withLock {
        if !_cancelled { _demand += more }
      }
    }
    return more
  }

  private func _receiveComp(_ completion: Subscribers.Completion<Downstream.Failure>, isSuffix: Bool) {
    switch completion {
    case .failure:
      let dropped: (Downstream?, Subscription?, Suffix?) = _lock.withLock {
        if _cancelled { return (nil, nil, nil) }
        _cancelled = true
        let d = _downstream
        let a = _activeSub
        let s = _suffix
        _downstream = nil
        _activeSub = nil
        _suffix = nil
        return (d, a, s)
      }
      _ = dropped.1
      _ = dropped.2
      dropped.0?.receive(completion: completion)
    case .finished:
      if !isSuffix {
        let (suf, oldActive): (Suffix?, Subscription?) = _lock.withLock {
          if _cancelled { return (nil, nil) }
          let a = _activeSub
          _activeSub = nil
          let s = _suffix
          _suffix = nil
          return (s, a)
        }
        _ = oldActive
        if let s = suf {
          let sub = AnySubscriber<Downstream.Input, Downstream.Failure>(
            receiveSubscription: { [weak self] sub in self?._receiveSub(sub, isSuffix: true) },
            receiveValue: { [weak self] v in self?._receiveVal(v) ?? .none },
            receiveCompletion: { [weak self] c in self?._receiveComp(c, isSuffix: true) }
          )
          s.receive(subscriber: sub)
          return
        }
      }
      let dropped: (Downstream?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        _cancelled = true
        let d = _downstream
        let a = _activeSub
        _downstream = nil
        _activeSub = nil
        return (d, a)
      }
      _ = dropped.1
      dropped.0?.receive(completion: .finished)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let sub: Subscription? = _lock.withLock {
      guard !_cancelled else { return nil }
      _demand += demand
      return _activeSub
    }
    sub?.request(demand)
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, Suffix?) = _lock.withLock {
      _cancelled = true
      let s = _activeSub
      let d = _downstream
      let suf = _suffix
      _activeSub = nil
      _downstream = nil
      _suffix = nil
      return (s, d, suf)
    }
    dropped.0?.cancel()
    _ = dropped.1
    _ = dropped.2
  }
}

extension Publisher {
  public func prepend(_ elements: Output...) -> Publishers.Concatenate<Publishers.Sequence<[Output], Failure>, Self> {
    return Publishers.Concatenate(
      prefix: Publishers.Sequence(sequence: elements),
      suffix: self
    )
  }

  public func prepend<S: Swift.Sequence>(_ elements: S) -> Publishers.Concatenate<Publishers.Sequence<S, Failure>, Self>
    where S.Element == Output
  {
    return Publishers.Concatenate(
      prefix: Publishers.Sequence(sequence: elements),
      suffix: self
    )
  }

  public func prepend<P: Publisher>(_ publisher: P) -> Publishers.Concatenate<P, Self>
    where P.Output == Output, P.Failure == Failure
  {
    return Publishers.Concatenate(prefix: publisher, suffix: self)
  }

  public func append(_ elements: Output...) -> Publishers.Concatenate<Self, Publishers.Sequence<[Output], Failure>> {
    return Publishers.Concatenate(
      prefix: self,
      suffix: Publishers.Sequence(sequence: elements)
    )
  }

  public func append<S: Swift.Sequence>(_ elements: S) -> Publishers.Concatenate<Self, Publishers.Sequence<S, Failure>>
    where S.Element == Output
  {
    return Publishers.Concatenate(
      prefix: self,
      suffix: Publishers.Sequence(sequence: elements)
    )
  }

  public func append<P: Publisher>(_ publisher: P) -> Publishers.Concatenate<Self, P>
    where P.Output == Output, P.Failure == Failure
  {
    return Publishers.Concatenate(prefix: self, suffix: publisher)
  }
}

/* --- Publishers.Merge / Merge3 / Merge4 / Merge5 / Merge6 / MergeMany --- */

private final class _MergeCoordinator<Output, Failure: Error, Downstream: Subscriber>: Subscription
  where Downstream.Input == Output, Downstream.Failure == Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _subscriptions: [Int: Subscription] = [:]
  private var _remaining: Int
  private var _demand: Subscribers.Demand = .none
  private var _cancelled = false

  init(downstream: Downstream, count: Int) {
    self._downstream = downstream
    self._remaining = count
  }

  func attach<P: Publisher>(_ publisher: P, index: Int)
    where P.Output == Output, P.Failure == Failure
  {
    let sub = AnySubscriber<Output, Failure>(
      receiveSubscription: { [weak self] s in self?._receiveSub(s, index: index) },
      receiveValue: { [weak self] v in self?._receiveVal(v) ?? .none },
      receiveCompletion: { [weak self] c in self?._receiveComp(c, index: index) }
    )
    publisher.receive(subscriber: sub)
  }

  private func _receiveSub(_ subscription: Subscription, index: Int) {
    let (shouldCancel, req): (Bool, Subscribers.Demand) = _lock.withLock {
      if _cancelled { return (true, .none) }
      _subscriptions[index] = subscription
      return (false, _demand)
    }
    if shouldCancel {
      subscription.cancel()
    } else if req > 0 {
      subscription.request(req)
    }
  }

  private func _receiveVal(_ value: Output) -> Subscribers.Demand {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, let d = _downstream else { return nil }
      if _demand > 0 { _demand -= 1 }
      return d
    }
    guard let d = ds else { return .none }
    let more = d.receive(value)
    if more > 0 {
      _lock.withLock {
        if !_cancelled { _demand += more }
      }
    }
    return more
  }

  private func _receiveComp(_ completion: Subscribers.Completion<Failure>, index: Int) {
    switch completion {
    case .failure(let err):
      let dropped: (Downstream?, [Subscription], Subscription?) = _lock.withLock {
        if _cancelled { return (nil, [], nil) }
        _cancelled = true
        let d = _downstream
        _downstream = nil
        let cur = _subscriptions.removeValue(forKey: index)
        let list = Array(_subscriptions.values)
        _subscriptions.removeAll()
        return (d, list, cur)
      }
      _ = dropped.2
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        let cur = _subscriptions.removeValue(forKey: index)
        _remaining -= 1
        if _remaining <= 0 {
          _cancelled = true
          let d = _downstream
          _downstream = nil
          return (d, cur)
        }
        return (nil, cur)
      }
      _ = dropped.1
      dropped.0?.receive(completion: .finished)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let subs: [Subscription] = _lock.withLock {
      guard !_cancelled else { return [] }
      _demand += demand
      return Array(_subscriptions.values)
    }
    for s in subs {
      s.request(demand)
    }
  }

  func cancel() {
    let dropped: ([Subscription], Downstream?) = _lock.withLock {
      _cancelled = true
      let d = _downstream
      _downstream = nil
      let list = Array(_subscriptions.values)
      _subscriptions.removeAll()
      return (list, d)
    }
    for s in dropped.0 {
      s.cancel()
    }
    _ = dropped.1
  }
}

extension Publishers {
  public struct Merge<A: Publisher, B: Publisher>: Publisher
    where A.Failure == B.Failure, A.Output == B.Output
  {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B

    public init(_ a: A, _ b: B) {
      self.a = a
      self.b = b
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: 2)
      subscriber.receive(subscription: coord)
      coord.attach(a, index: 0)
      coord.attach(b, index: 1)
    }

    public func merge<P: Publisher>(with other: P) -> Publishers.Merge3<A, B, P>
      where P.Failure == B.Failure, P.Output == B.Output
    {
      return Publishers.Merge3(a, b, other)
    }
  }

  public struct Merge3<A: Publisher, B: Publisher, C: Publisher>: Publisher
    where A.Failure == B.Failure, B.Failure == C.Failure,
          A.Output == B.Output, B.Output == C.Output
  {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C

    public init(_ a: A, _ b: B, _ c: C) {
      self.a = a
      self.b = b
      self.c = c
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: 3)
      subscriber.receive(subscription: coord)
      coord.attach(a, index: 0)
      coord.attach(b, index: 1)
      coord.attach(c, index: 2)
    }

    public func merge<P: Publisher>(with other: P) -> Publishers.Merge4<A, B, C, P>
      where P.Failure == C.Failure, P.Output == C.Output
    {
      return Publishers.Merge4(a, b, c, other)
    }
  }

  public struct Merge4<A: Publisher, B: Publisher, C: Publisher, D: Publisher>: Publisher
    where A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure,
          A.Output == B.Output, B.Output == C.Output, C.Output == D.Output
  {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D

    public init(_ a: A, _ b: B, _ c: C, _ d: D) {
      self.a = a
      self.b = b
      self.c = c
      self.d = d
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: 4)
      subscriber.receive(subscription: coord)
      coord.attach(a, index: 0)
      coord.attach(b, index: 1)
      coord.attach(c, index: 2)
      coord.attach(d, index: 3)
    }

    public func merge<P: Publisher>(with other: P) -> Publishers.Merge5<A, B, C, D, P>
      where P.Failure == D.Failure, P.Output == D.Output
    {
      return Publishers.Merge5(a, b, c, d, other)
    }
  }

  public struct Merge5<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher>: Publisher
    where A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure, D.Failure == E.Failure,
          A.Output == B.Output, B.Output == C.Output, C.Output == D.Output, D.Output == E.Output
  {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E

    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E) {
      self.a = a
      self.b = b
      self.c = c
      self.d = d
      self.e = e
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: 5)
      subscriber.receive(subscription: coord)
      coord.attach(a, index: 0)
      coord.attach(b, index: 1)
      coord.attach(c, index: 2)
      coord.attach(d, index: 3)
      coord.attach(e, index: 4)
    }

    public func merge<P: Publisher>(with other: P) -> Publishers.Merge6<A, B, C, D, E, P>
      where P.Failure == E.Failure, P.Output == E.Output
    {
      return Publishers.Merge6(a, b, c, d, e, other)
    }
  }

  public struct Merge6<A: Publisher, B: Publisher, C: Publisher, D: Publisher, E: Publisher, F: Publisher>: Publisher
    where A.Failure == B.Failure, B.Failure == C.Failure, C.Failure == D.Failure,
          D.Failure == E.Failure, E.Failure == F.Failure,
          A.Output == B.Output, B.Output == C.Output, C.Output == D.Output,
          D.Output == E.Output, E.Output == F.Output
  {
    public typealias Output = A.Output
    public typealias Failure = A.Failure
    public let a: A
    public let b: B
    public let c: C
    public let d: D
    public let e: E
    public let f: F

    public init(_ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F) {
      self.a = a
      self.b = b
      self.c = c
      self.d = d
      self.e = e
      self.f = f
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: 6)
      subscriber.receive(subscription: coord)
      coord.attach(a, index: 0)
      coord.attach(b, index: 1)
      coord.attach(c, index: 2)
      coord.attach(d, index: 3)
      coord.attach(e, index: 4)
      coord.attach(f, index: 5)
    }
  }

  public struct MergeMany<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure
    public let publishers: [Upstream]

    public init(_ upstream: Upstream...) {
      self.publishers = upstream
    }

    public init<S: Swift.Sequence>(_ upstream: S) where S.Element == Upstream {
      self.publishers = Array(upstream)
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      if publishers.isEmpty {
        subscriber.receive(subscription: Subscriptions.empty)
        subscriber.receive(completion: .finished)
        return
      }
      let coord = _MergeCoordinator<Output, Failure, S>(downstream: subscriber, count: publishers.count)
      subscriber.receive(subscription: coord)
      for (idx, pub) in publishers.enumerated() {
        coord.attach(pub, index: idx)
      }
    }
  }
}

extension Publisher {
  public func merge<P: Publisher>(with other: P) -> Publishers.Merge<Self, P>
    where Self.Failure == P.Failure, Self.Output == P.Output
  {
    return Publishers.Merge(self, other)
  }
}

/* --- Publishers.CombineLatest & CombineLatest3 --- */

extension Publishers {
  public struct CombineLatest<A: Publisher, B: Publisher>: Publisher
    where A.Failure == B.Failure
  {
    public typealias Output = (A.Output, B.Output)
    public typealias Failure = A.Failure

    public let a: A
    public let b: B

    public init(_ a: A, _ b: B) {
      self.a = a
      self.b = b
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _CombineLatest2Inner<A.Output, B.Output, Failure, S>(downstream: subscriber)
      subscriber.receive(subscription: inner)
      inner.attach(a: a, b: b)
    }
  }

  public struct CombineLatest3<A: Publisher, B: Publisher, C: Publisher>: Publisher
    where A.Failure == B.Failure, B.Failure == C.Failure
  {
    public typealias Output = (A.Output, B.Output, C.Output)
    public typealias Failure = A.Failure

    public let a: A
    public let b: B
    public let c: C

    public init(_ a: A, _ b: B, _ c: C) {
      self.a = a
      self.b = b
      self.c = c
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _CombineLatest3Inner<A.Output, B.Output, C.Output, Failure, S>(downstream: subscriber)
      subscriber.receive(subscription: inner)
      inner.attach(a: a, b: b, c: c)
    }
  }
}

private final class _CombineLatest2Inner<A, B, Failure: Error, Downstream: Subscriber>: Subscription
  where Downstream.Input == (A, B), Downstream.Failure == Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _subA: Subscription?
  private var _subB: Subscription?
  private var _valA: A?
  private var _valB: B?
  private var _finishedA = false
  private var _finishedB = false
  private var _demand: Subscribers.Demand = .none
  private var _pendingEmit = false
  private var _cancelled = false

  init(downstream: Downstream) {
    self._downstream = downstream
  }

  func attach<PA: Publisher, PB: Publisher>(a: PA, b: PB)
    where PA.Output == A, PA.Failure == Failure, PB.Output == B, PB.Failure == Failure
  {
    a.receive(subscriber: AnySubscriber<A, Failure>(
      receiveSubscription: { [weak self] s in self?._setSub(s, isA: true) },
      receiveValue: { [weak self] v in self?._recvA(v) ?? .none },
      receiveCompletion: { [weak self] c in self?._recvComp(c, isA: true) }
    ))
    b.receive(subscriber: AnySubscriber<B, Failure>(
      receiveSubscription: { [weak self] s in self?._setSub(s, isA: false) },
      receiveValue: { [weak self] v in self?._recvB(v) ?? .none },
      receiveCompletion: { [weak self] c in self?._recvComp(c, isA: false) }
    ))
  }

  private func _setSub(_ s: Subscription, isA: Bool) {
    let cancelNow: Bool = _lock.withLock {
      if _cancelled { return true }
      if isA { _subA = s } else { _subB = s }
      return false
    }
    if cancelNow {
      s.cancel()
    } else {
      s.request(.unlimited)
    }
  }

  private func _recvA(_ v: A) -> Subscribers.Demand {
    var oldA: A?
    let out: (Downstream, A, B)? = _lock.withLock {
      guard !_cancelled, let ds = _downstream else { return nil }
      oldA = _valA
      _valA = v
      guard let b = _valB else { return nil }
      if _demand > 0 {
        _demand -= 1
        _pendingEmit = false
        return (ds, v, b)
      }
      _pendingEmit = true
      return nil
    }
    _ = oldA
    if let (ds, a, b) = out {
      let more = ds.receive((a, b))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _recvB(_ v: B) -> Subscribers.Demand {
    var oldB: B?
    let out: (Downstream, A, B)? = _lock.withLock {
      guard !_cancelled, let ds = _downstream else { return nil }
      oldB = _valB
      _valB = v
      guard let a = _valA else { return nil }
      if _demand > 0 {
        _demand -= 1
        _pendingEmit = false
        return (ds, a, v)
      }
      _pendingEmit = true
      return nil
    }
    _ = oldB
    if let (ds, a, b) = out {
      let more = ds.receive((a, b))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _recvComp(_ comp: Subscribers.Completion<Failure>, isA: Bool) {
    switch comp {
    case .failure(let err):
      let dropped: (Downstream?, [Subscription], A?, B?) = _lock.withLock {
        if _cancelled { return (nil, [], nil, nil) }
        _cancelled = true
        _pendingEmit = false
        let d = _downstream
        let va = _valA
        let vb = _valB
        _downstream = nil
        _valA = nil
        _valB = nil
        let list = [_subA, _subB].compactMap { $0 }
        _subA = nil
        _subB = nil
        return (d, list, va, vb)
      }
      _ = dropped.2
      _ = dropped.3
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, [Subscription], A?, B?) = _lock.withLock {
        if _cancelled { return (nil, [], nil, nil) }
        if isA { _finishedA = true } else { _finishedB = true }
        let impossible = (isA && _valA == nil) || (!isA && _valB == nil)
        if (_finishedA && _finishedB) || impossible {
          _cancelled = true
          _pendingEmit = false
          let d = _downstream
          let va = _valA
          let vb = _valB
          _downstream = nil
          _valA = nil
          _valB = nil
          let list = [_subA, _subB].compactMap { $0 }
          _subA = nil
          _subB = nil
          return (d, list, va, vb)
        }
        return (nil, [], nil, nil)
      }
      _ = dropped.2
      _ = dropped.3
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .finished)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let emit: (Downstream, A, B)? = _lock.withLock {
      guard !_cancelled else { return nil }
      _demand += demand
      if _pendingEmit, let ds = _downstream, let a = _valA, let b = _valB, _demand > 0 {
        _demand -= 1
        _pendingEmit = false
        return (ds, a, b)
      }
      return nil
    }
    if let (ds, a, b) = emit {
      let more = ds.receive((a, b))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
  }

  func cancel() {
    let dropped: ([Subscription], Downstream?, A?, B?) = _lock.withLock {
      _cancelled = true
      _pendingEmit = false
      let d = _downstream
      let va = _valA
      let vb = _valB
      _downstream = nil
      _valA = nil
      _valB = nil
      let list = [_subA, _subB].compactMap { $0 }
      _subA = nil
      _subB = nil
      return (list, d, va, vb)
    }
    for s in dropped.0 { s.cancel() }
    _ = dropped.1
    _ = dropped.2
    _ = dropped.3
  }
}

private final class _CombineLatest3Inner<A, B, C, Failure: Error, Downstream: Subscriber>: Subscription
  where Downstream.Input == (A, B, C), Downstream.Failure == Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _subs: [Subscription?] = [nil, nil, nil]
  private var _valA: A?
  private var _valB: B?
  private var _valC: C?
  private var _finished: [Bool] = [false, false, false]
  private var _demand: Subscribers.Demand = .none
  private var _pendingEmit = false
  private var _cancelled = false

  init(downstream: Downstream) {
    self._downstream = downstream
  }

  func attach<PA: Publisher, PB: Publisher, PC: Publisher>(a: PA, b: PB, c: PC)
    where PA.Output == A, PA.Failure == Failure,
          PB.Output == B, PB.Failure == Failure,
          PC.Output == C, PC.Failure == Failure
  {
    a.receive(subscriber: AnySubscriber<A, Failure>(
      receiveSubscription: { [weak self] s in self?._setSub(s, idx: 0) },
      receiveValue: { [weak self] v in self?._recv(a: v) ?? .none },
      receiveCompletion: { [weak self] comp in self?._recvComp(comp, idx: 0) }
    ))
    b.receive(subscriber: AnySubscriber<B, Failure>(
      receiveSubscription: { [weak self] s in self?._setSub(s, idx: 1) },
      receiveValue: { [weak self] v in self?._recv(b: v) ?? .none },
      receiveCompletion: { [weak self] comp in self?._recvComp(comp, idx: 1) }
    ))
    c.receive(subscriber: AnySubscriber<C, Failure>(
      receiveSubscription: { [weak self] s in self?._setSub(s, idx: 2) },
      receiveValue: { [weak self] v in self?._recv(c: v) ?? .none },
      receiveCompletion: { [weak self] comp in self?._recvComp(comp, idx: 2) }
    ))
  }

  private func _setSub(_ s: Subscription, idx: Int) {
    let cancelNow: Bool = _lock.withLock {
      if _cancelled { return true }
      _subs[idx] = s
      return false
    }
    if cancelNow { s.cancel() } else { s.request(.unlimited) }
  }

  private func _tryEmitLocked() -> (Downstream, A, B, C)? {
    guard !_cancelled, let ds = _downstream, let a = _valA, let b = _valB, let c = _valC else {
      return nil
    }
    if _demand > 0 {
      _demand -= 1
      _pendingEmit = false
      return (ds, a, b, c)
    }
    _pendingEmit = true
    return nil
  }

  private func _recv(a: A) -> Subscribers.Demand {
    var oldA: A?
    let out = _lock.withLock { () -> (Downstream, A, B, C)? in
      guard !_cancelled else { return nil }
      oldA = _valA
      _valA = a
      return _tryEmitLocked()
    }
    _ = oldA
    if let (ds, va, vb, vc) = out {
      let more = ds.receive((va, vb, vc))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _recv(b: B) -> Subscribers.Demand {
    var oldB: B?
    let out = _lock.withLock { () -> (Downstream, A, B, C)? in
      guard !_cancelled else { return nil }
      oldB = _valB
      _valB = b
      return _tryEmitLocked()
    }
    _ = oldB
    if let (ds, va, vb, vc) = out {
      let more = ds.receive((va, vb, vc))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _recv(c: C) -> Subscribers.Demand {
    var oldC: C?
    let out = _lock.withLock { () -> (Downstream, A, B, C)? in
      guard !_cancelled else { return nil }
      oldC = _valC
      _valC = c
      return _tryEmitLocked()
    }
    _ = oldC
    if let (ds, va, vb, vc) = out {
      let more = ds.receive((va, vb, vc))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _recvComp(_ comp: Subscribers.Completion<Failure>, idx: Int) {
    switch comp {
    case .failure(let err):
      let dropped: (Downstream?, [Subscription], A?, B?, C?) = _lock.withLock {
        if _cancelled { return (nil, [], nil, nil, nil) }
        _cancelled = true
        _pendingEmit = false
        let d = _downstream
        let va = _valA; let vb = _valB; let vc = _valC
        _downstream = nil; _valA = nil; _valB = nil; _valC = nil
        let l = _subs.compactMap { $0 }
        _subs = [nil, nil, nil]
        return (d, l, va, vb, vc)
      }
      _ = dropped.2; _ = dropped.3; _ = dropped.4
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, [Subscription], A?, B?, C?) = _lock.withLock {
        if _cancelled { return (nil, [], nil, nil, nil) }
        _finished[idx] = true
        let missing = (idx == 0 && _valA == nil) || (idx == 1 && _valB == nil) || (idx == 2 && _valC == nil)
        if (_finished[0] && _finished[1] && _finished[2]) || missing {
          _cancelled = true
          _pendingEmit = false
          let d = _downstream
          let va = _valA; let vb = _valB; let vc = _valC
          _downstream = nil; _valA = nil; _valB = nil; _valC = nil
          let l = _subs.compactMap { $0 }
          _subs = [nil, nil, nil]
          return (d, l, va, vb, vc)
        }
        return (nil, [], nil, nil, nil)
      }
      _ = dropped.2; _ = dropped.3; _ = dropped.4
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .finished)
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let emit: (Downstream, A, B, C)? = _lock.withLock {
      guard !_cancelled else { return nil }
      _demand += demand
      if _pendingEmit, let ds = _downstream, let a = _valA, let b = _valB, let c = _valC, _demand > 0 {
        _demand -= 1
        _pendingEmit = false
        return (ds, a, b, c)
      }
      return nil
    }
    if let (ds, va, vb, vc) = emit {
      let more = ds.receive((va, vb, vc))
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
  }

  func cancel() {
    let dropped: ([Subscription], Downstream?, A?, B?, C?) = _lock.withLock {
      _cancelled = true
      _pendingEmit = false
      let d = _downstream
      let va = _valA; let vb = _valB; let vc = _valC
      _downstream = nil; _valA = nil; _valB = nil; _valC = nil
      let l = _subs.compactMap { $0 }
      _subs = [nil, nil, nil]
      return (l, d, va, vb, vc)
    }
    for s in dropped.0 { s.cancel() }
    _ = dropped.1; _ = dropped.2; _ = dropped.3; _ = dropped.4
  }
}

extension Publisher {
  public func combineLatest<P: Publisher>(_ other: P) -> Publishers.CombineLatest<Self, P>
    where Self.Failure == P.Failure
  {
    return Publishers.CombineLatest(self, other)
  }

  public func combineLatest<P: Publisher, Q: Publisher>(
    _ publisher1: P,
    _ publisher2: Q
  ) -> Publishers.CombineLatest3<Self, P, Q>
    where Self.Failure == P.Failure, P.Failure == Q.Failure
  {
    return Publishers.CombineLatest3(self, publisher1, publisher2)
  }
}

/* --- Scheduler Operators: ReceiveOn, SubscribeOn, Debounce, Throttle, Delay --- */

extension Publishers {
  public struct ReceiveOn<Upstream: Publisher, Context: Scheduler>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let scheduler: Context
    public let options: Context.SchedulerOptions?

    public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
      self.upstream = upstream
      self.scheduler = scheduler
      self.options = options
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _ReceiveOnInner(downstream: subscriber, scheduler: scheduler, options: options)
      upstream.receive(subscriber: inner)
    }
  }

  public struct SubscribeOn<Upstream: Publisher, Context: Scheduler>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let scheduler: Context
    public let options: Context.SchedulerOptions?

    public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
      self.upstream = upstream
      self.scheduler = scheduler
      self.options = options
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _SubscribeOnInner(
        upstream: upstream,
        downstream: subscriber,
        scheduler: scheduler,
        options: options
      )
      subscriber.receive(subscription: inner)
      inner.start()
    }
  }

  public struct Debounce<Upstream: Publisher, Context: Scheduler>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let dueTime: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let options: Context.SchedulerOptions?

    public init(
      upstream: Upstream,
      dueTime: Context.SchedulerTimeType.Stride,
      scheduler: Context,
      options: Context.SchedulerOptions?
    ) {
      self.upstream = upstream
      self.dueTime = dueTime
      self.scheduler = scheduler
      self.options = options
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _DebounceInner(
        downstream: subscriber,
        dueTime: dueTime,
        scheduler: scheduler,
        options: options
      )
      upstream.receive(subscriber: inner)
    }
  }

  public struct Throttle<Upstream: Publisher, Context: Scheduler>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let interval: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let latest: Bool

    public init(
      upstream: Upstream,
      interval: Context.SchedulerTimeType.Stride,
      scheduler: Context,
      latest: Bool
    ) {
      self.upstream = upstream
      self.interval = interval
      self.scheduler = scheduler
      self.latest = latest
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _ThrottleInner(
        downstream: subscriber,
        interval: interval,
        scheduler: scheduler,
        latest: latest
      )
      upstream.receive(subscriber: inner)
    }
  }

  public struct Delay<Upstream: Publisher, Context: Scheduler>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let interval: Context.SchedulerTimeType.Stride
    public let tolerance: Context.SchedulerTimeType.Stride
    public let scheduler: Context
    public let options: Context.SchedulerOptions?

    public init(
      upstream: Upstream,
      interval: Context.SchedulerTimeType.Stride,
      tolerance: Context.SchedulerTimeType.Stride,
      scheduler: Context,
      options: Context.SchedulerOptions?
    ) {
      self.upstream = upstream
      self.interval = interval
      self.tolerance = tolerance
      self.scheduler = scheduler
      self.options = options
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _DelayInner(
        downstream: subscriber,
        interval: interval,
        tolerance: tolerance,
        scheduler: scheduler,
        options: options
      )
      upstream.receive(subscriber: inner)
    }
  }
}

private enum _RxOnEvent<Input, Failure: Error> {
  case value(Input)
  case completion(Subscribers.Completion<Failure>)
}

private final class _ReceiveOnInner<Downstream: Subscriber, Context: Scheduler>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _scheduler: Context
  private let _options: Context.SchedulerOptions?
  private var _events: [_RxOnEvent<Input, Failure>?] = []
  private var _head: Int = 0
  private var _draining = false
  private var _cancelled = false

  init(downstream: Downstream, scheduler: Context, options: Context.SchedulerOptions?) {
    self._downstream = downstream
    self._scheduler = scheduler
    self._options = options
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds {
      d.receive(subscription: self)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    let up = _lock.withLock { _upstream }
    up?.request(demand)
  }

  private func _enqueue(_ ev: _RxOnEvent<Input, Failure>) {
    let shouldSchedule: Bool = _lock.withLock {
      if _cancelled { return false }
      _events.append(ev)
      if _draining { return false }
      _draining = true
      return true
    }
    if shouldSchedule {
      _scheduler.schedule(options: _options) { [weak self] in
        self?._drainLoop()
      }
    }
  }

  private func _drainLoop() {
    while true {
      let step: (Downstream?, _RxOnEvent<Input, Failure>?, Subscription?, [_RxOnEvent<Input, Failure>?]) = _lock.withLock {
        if _cancelled || _head >= _events.count {
          _draining = false
          if _head >= _events.count && !_events.isEmpty {
            let old = _events
            _events = []
            _head = 0
            return (nil, nil, nil, old)
          }
          return (nil, nil, nil, [])
        }
        let ev = _events[_head]
        _events[_head] = nil
        _head += 1
        if _head >= _events.count {
          _events.removeAll(keepingCapacity: true)
          _head = 0
        }
        guard let item = ev else { return (nil, nil, nil, []) }
        switch item {
        case .value:
          return (_downstream, item, nil, [])
        case .completion:
          _cancelled = true
          _draining = false
          let d = _downstream
          let u = _upstream
          let rest = _events
          _downstream = nil
          _upstream = nil
          _events = []
          _head = 0
          return (d, item, u, rest)
        }
      }
      _ = step.2
      _ = step.3
      guard let ev = step.1 else { return }
      switch ev {
      case .value(let input):
        if let d = step.0 {
          let more = d.receive(input)
          if more > 0 {
            let up = _lock.withLock { _upstream }
            up?.request(more)
          }
        }
      case .completion(let comp):
        step.0?.receive(completion: comp)
        return
      }
    }
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    _enqueue(.value(input))
    return .none
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _enqueue(.completion(completion))
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, [_RxOnEvent<Input, Failure>?]) = _lock.withLock {
      _cancelled = true
      let u = _upstream
      let d = _downstream
      let evs = _events
      _upstream = nil
      _downstream = nil
      _events = []
      _head = 0
      return (u, d, evs)
    }
    dropped.0?.cancel()
    _ = dropped.1
    _ = dropped.2
  }
}

private final class _SubscribeOnInner<Upstream: Publisher, Downstream: Subscriber, Context: Scheduler>: Subscription
  where Upstream.Output == Downstream.Input, Upstream.Failure == Downstream.Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _upstreamPub: Upstream?
  private var _downstream: Downstream?
  private var _upstreamSub: Subscription?
  private let _scheduler: Context
  private let _options: Context.SchedulerOptions?
  private var _pendingDemand: Subscribers.Demand = .none
  private var _cancelled = false

  init(upstream: Upstream, downstream: Downstream, scheduler: Context, options: Context.SchedulerOptions?) {
    self._upstreamPub = upstream
    self._downstream = downstream
    self._scheduler = scheduler
    self._options = options
  }

  func start() {
    _scheduler.schedule(options: _options) { [weak self] in
      guard let self = self else { return }
      let pub: Upstream? = self._lock.withLock {
        if self._cancelled { return nil }
        let p = self._upstreamPub
        self._upstreamPub = nil
        return p
      }
      guard let p = pub else { return }
      let sub = AnySubscriber<Upstream.Output, Upstream.Failure>(
        receiveSubscription: { [weak self] s in self?._onSub(s) },
        receiveValue: { [weak self] v in self?._onVal(v) ?? .none },
        receiveCompletion: { [weak self] c in self?._onComp(c) }
      )
      p.receive(subscriber: sub)
    }
  }

  private func _onSub(_ s: Subscription) {
    let (cancelNow, req): (Bool, Subscribers.Demand) = _lock.withLock {
      if _cancelled { return (true, .none) }
      _upstreamSub = s
      let d = _pendingDemand
      _pendingDemand = .none
      return (false, d)
    }
    if cancelNow { s.cancel() } else if req > 0 { s.request(req) }
  }

  private func _onVal(_ v: Upstream.Output) -> Subscribers.Demand {
    let ds = _lock.withLock { _cancelled ? nil : _downstream }
    return ds?.receive(v) ?? .none
  }

  private func _onComp(_ c: Subscribers.Completion<Upstream.Failure>) {
    let dropped: (Downstream?, Subscription?, Upstream?) = _lock.withLock {
      if _cancelled { return (nil, nil, nil) }
      _cancelled = true
      let d = _downstream
      let u = _upstreamSub
      let p = _upstreamPub
      _downstream = nil
      _upstreamSub = nil
      _upstreamPub = nil
      return (d, u, p)
    }
    _ = dropped.1
    _ = dropped.2
    dropped.0?.receive(completion: c)
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    _scheduler.schedule(options: _options) { [weak self] in
      guard let self = self else { return }
      let sub: Subscription? = self._lock.withLock {
        if self._cancelled { return nil }
        if let u = self._upstreamSub { return u }
        self._pendingDemand += demand
        return nil
      }
      sub?.request(demand)
    }
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, Upstream?) = _lock.withLock {
      _cancelled = true
      let u = _upstreamSub
      let d = _downstream
      let p = _upstreamPub
      _upstreamSub = nil
      _downstream = nil
      _upstreamPub = nil
      return (u, d, p)
    }
    _ = dropped.1
    _ = dropped.2
    if let sub = dropped.0 {
      _scheduler.schedule(options: _options) {
        sub.cancel()
      }
    }
  }
}

private final class _DebounceInner<Downstream: Subscriber, Context: Scheduler>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _dueTime: Context.SchedulerTimeType.Stride
  private let _scheduler: Context
  private let _options: Context.SchedulerOptions?
  private var _demand: Subscribers.Demand = .none
  private var _generation: UInt64 = 0
  private var _pending: Input?
  private var _cancelled = false

  init(
    downstream: Downstream,
    dueTime: Context.SchedulerTimeType.Stride,
    scheduler: Context,
    options: Context.SchedulerOptions?
  ) {
    self._downstream = downstream
    self._dueTime = dueTime
    self._scheduler = scheduler
    self._options = options
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds {
      d.receive(subscription: self)
      subscription.request(.unlimited)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    _lock.withLock {
      if !_cancelled { _demand += demand }
    }
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    var oldPending: Input?
    let gen: UInt64 = _lock.withLock {
      if _cancelled { return 0 }
      _generation &+= 1
      if _generation == 0 { _generation = 1 }
      oldPending = _pending
      _pending = input
      return _generation
    }
    _ = oldPending
    guard gen != 0 else { return .none }
    let due = _scheduler.now.advanced(by: _dueTime)
    _scheduler.schedule(after: due, tolerance: _scheduler.minimumTolerance, options: _options) { [weak self] in
      guard let self = self else { return }
      let emit: (Downstream, Input)? = self._lock.withLock {
        guard !self._cancelled,
              self._generation == gen,
              let val = self._pending,
              let ds = self._downstream,
              self._demand > 0 else {
          return nil
        }
        self._pending = nil
        self._demand -= 1
        return (ds, val)
      }
      if let (ds, val) = emit {
        let more = ds.receive(val)
        if more > 0 {
          self._lock.withLock {
            if !self._cancelled { self._demand += more }
          }
        }
      }
    }
    return .none
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _scheduler.schedule(options: _options) { [weak self] in
      guard let self = self else { return }
      let dropped: (Downstream?, Subscription?, Input?) = self._lock.withLock {
        if self._cancelled { return (nil, nil, nil) }
        self._cancelled = true
        let p = self._pending
        let d = self._downstream
        let u = self._upstream
        self._pending = nil
        self._downstream = nil
        self._upstream = nil
        return (d, u, p)
      }
      _ = dropped.1
      _ = dropped.2
      dropped.0?.receive(completion: completion)
    }
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, Input?) = _lock.withLock {
      _cancelled = true
      let p = _pending
      let u = _upstream
      let d = _downstream
      _pending = nil
      _upstream = nil
      _downstream = nil
      return (u, d, p)
    }
    dropped.0?.cancel()
    _ = dropped.1
    _ = dropped.2
  }
}

private final class _ThrottleInner<Downstream: Subscriber, Context: Scheduler>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _interval: Context.SchedulerTimeType.Stride
  private let _scheduler: Context
  private let _latest: Bool
  private var _demand: Subscribers.Demand = .none
  private var _windowActive = false
  private var _pending: Input?
  private var _cancelled = false

  init(
    downstream: Downstream,
    interval: Context.SchedulerTimeType.Stride,
    scheduler: Context,
    latest: Bool
  ) {
    self._downstream = downstream
    self._interval = interval
    self._scheduler = scheduler
    self._latest = latest
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds {
      d.receive(subscription: self)
      subscription.request(.unlimited)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let emit: (Downstream, Input)? = _lock.withLock {
      guard !_cancelled else { return nil }
      _demand += demand
      if !_windowActive, let val = _pending, let ds = _downstream, _demand > 0 {
        _windowActive = true
        _pending = nil
        _demand -= 1
        return (ds, val)
      }
      return nil
    }
    if let (ds, val) = emit {
      _scheduleWindowEnd()
      let more = ds.receive(val)
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    var oldPending: Input?
    let emitNow: (Downstream, Input)? = _lock.withLock {
      guard !_cancelled, let ds = _downstream else { return nil }
      if !_windowActive {
        if _demand > 0 {
          _windowActive = true
          _demand -= 1
          return (ds, input)
        }
        if _latest || _pending == nil {
          oldPending = _pending
          _pending = input
        }
        return nil
      }
      if _latest || _pending == nil {
        oldPending = _pending
        _pending = input
      }
      return nil
    }
    _ = oldPending

    if let (ds, val) = emitNow {
      _scheduleWindowEnd()
      let more = ds.receive(val)
      if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    }
    return .none
  }

  private func _scheduleWindowEnd() {
    let fireAt = _scheduler.now.advanced(by: _interval)
    _scheduler.schedule(after: fireAt, tolerance: _scheduler.minimumTolerance, options: nil) { [weak self] in
      guard let self = self else { return }
      let emit: (Downstream, Input)? = self._lock.withLock {
        if self._cancelled { return nil }
        if let val = self._pending, let ds = self._downstream, self._demand > 0 {
          self._pending = nil
          self._demand -= 1
          return (ds, val)
        }
        self._windowActive = false
        return nil
      }
      if let (ds, val) = emit {
        self._scheduleWindowEnd()
        let more = ds.receive(val)
        if more > 0 { self._lock.withLock { if !self._cancelled { self._demand += more } } }
      }
    }
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _scheduler.schedule(options: nil) { [weak self] in
      guard let self = self else { return }
      let dropped: (Downstream?, Subscription?, Input?) = self._lock.withLock {
        if self._cancelled { return (nil, nil, nil) }
        self._cancelled = true
        let p = self._pending
        let d = self._downstream
        let u = self._upstream
        self._pending = nil
        self._downstream = nil
        self._upstream = nil
        return (d, u, p)
      }
      _ = dropped.1
      _ = dropped.2
      dropped.0?.receive(completion: completion)
    }
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, Input?) = _lock.withLock {
      _cancelled = true
      let p = _pending
      let u = _upstream
      let d = _downstream
      _pending = nil
      _upstream = nil
      _downstream = nil
      return (u, d, p)
    }
    dropped.0?.cancel()
    _ = dropped.1
    _ = dropped.2
  }
}

private final class _DelayInner<Downstream: Subscriber, Context: Scheduler>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _interval: Context.SchedulerTimeType.Stride
  private let _tolerance: Context.SchedulerTimeType.Stride
  private let _scheduler: Context
  private let _options: Context.SchedulerOptions?
  private var _cancelled = false

  init(
    downstream: Downstream,
    interval: Context.SchedulerTimeType.Stride,
    tolerance: Context.SchedulerTimeType.Stride,
    scheduler: Context,
    options: Context.SchedulerOptions?
  ) {
    self._downstream = downstream
    self._interval = interval
    self._tolerance = tolerance
    self._scheduler = scheduler
    self._options = options
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds { d.receive(subscription: self) } else { subscription.cancel() }
  }

  func request(_ demand: Subscribers.Demand) {
    let up = _lock.withLock { _upstream }
    up?.request(demand)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    let fireAt = _scheduler.now.advanced(by: _interval)
    _scheduler.schedule(after: fireAt, tolerance: _tolerance, options: _options) { [weak self] in
      guard let self = self else { return }
      let ds = self._lock.withLock { self._cancelled ? nil : self._downstream }
      guard let d = ds else { return }
      let more = d.receive(input)
      if more > 0 {
        let up = self._lock.withLock { self._upstream }
        up?.request(more)
      }
    }
    return .none
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    let fireAt = _scheduler.now.advanced(by: _interval)
    _scheduler.schedule(after: fireAt, tolerance: _tolerance, options: _options) { [weak self] in
      guard let self = self else { return }
      let dropped: (Downstream?, Subscription?) = self._lock.withLock {
        if self._cancelled { return (nil, nil) }
        self._cancelled = true
        let d = self._downstream
        let u = self._upstream
        self._downstream = nil
        self._upstream = nil
        return (d, u)
      }
      _ = dropped.1
      dropped.0?.receive(completion: completion)
    }
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?) = _lock.withLock {
      _cancelled = true
      let u = _upstream
      let d = _downstream
      _upstream = nil
      _downstream = nil
      return (u, d)
    }
    dropped.0?.cancel()
    _ = dropped.1
  }
}

extension Publisher {
  public func receive<S: Scheduler>(
    on scheduler: S,
    options: S.SchedulerOptions? = nil
  ) -> Publishers.ReceiveOn<Self, S> {
    return Publishers.ReceiveOn(upstream: self, scheduler: scheduler, options: options)
  }

  public func subscribe<S: Scheduler>(
    on scheduler: S,
    options: S.SchedulerOptions? = nil
  ) -> Publishers.SubscribeOn<Self, S> {
    return Publishers.SubscribeOn(upstream: self, scheduler: scheduler, options: options)
  }

  public func debounce<S: Scheduler>(
    for dueTime: S.SchedulerTimeType.Stride,
    scheduler: S,
    options: S.SchedulerOptions? = nil
  ) -> Publishers.Debounce<Self, S> {
    return Publishers.Debounce(upstream: self, dueTime: dueTime, scheduler: scheduler, options: options)
  }

  public func throttle<S: Scheduler>(
    for interval: S.SchedulerTimeType.Stride,
    scheduler: S,
    latest: Bool
  ) -> Publishers.Throttle<Self, S> {
    return Publishers.Throttle(upstream: self, interval: interval, scheduler: scheduler, latest: latest)
  }

  public func delay<S: Scheduler>(
    for interval: S.SchedulerTimeType.Stride,
    tolerance: S.SchedulerTimeType.Stride? = nil,
    scheduler: S,
    options: S.SchedulerOptions? = nil
  ) -> Publishers.Delay<Self, S> {
    return Publishers.Delay(
      upstream: self,
      interval: interval,
      tolerance: tolerance ?? scheduler.minimumTolerance,
      scheduler: scheduler,
      options: options
    )
  }
}

/* --- Publishers.Autoconnect, Multicast, Share, HandleEvents, Print --- */

extension Publishers {
  public class Autoconnect<Upstream: ConnectablePublisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    private let _lock = _CombineLock()
    private var _refCount: Int = 0
    private var _connection: Cancellable?
    private var _connecting: Bool = false
    private var _connGen: UInt64 = 0

    public init(upstream: Upstream) {
      self.upstream = upstream
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _AutoconnectSub(parent: self, downstream: subscriber)
      _lock.withLock {
        _refCount += 1
      }
      upstream.receive(subscriber: inner)
      let connectGen: UInt64? = _lock.withLock {
        guard _refCount > 0, _connection == nil, !_connecting else { return nil }
        _connecting = true
        _connGen &+= 1
        return _connGen
      }
      if let myGen = connectGen {
        let conn = upstream.connect()
        let cancelExtra: Cancellable? = _lock.withLock {
          _connecting = false
          if _refCount == 0 || _connGen != myGen || _connection != nil {
            return conn
          }
          _connection = conn
          return nil
        }
        cancelExtra?.cancel()
      }
    }

    fileprivate func _decrement() {
      let conn: Cancellable? = _lock.withLock {
        guard _refCount > 0 else { return nil }
        _refCount -= 1
        if _refCount == 0 {
          _connGen &+= 1
          let c = _connection
          _connection = nil
          return c
        }
        return nil
      }
      conn?.cancel()
    }
  }

  public final class Multicast<Upstream: Publisher, SubjectType: Subject>: ConnectablePublisher
    where Upstream.Output == SubjectType.Output, Upstream.Failure == SubjectType.Failure
  {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let createSubject: () -> SubjectType
    private let _lock = _CombineLock()
    private var _subject: SubjectType?

    public init(upstream: Upstream, createSubject: @escaping () -> SubjectType) {
      self.upstream = upstream
      self.createSubject = createSubject
    }

    private func _getSubject() -> SubjectType {
      return _lock.withLock {
        if let s = _subject { return s }
        let s = createSubject()
        _subject = s
        return s
      }
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      _getSubject().receive(subscriber: subscriber)
    }

    public func connect() -> Cancellable {
      return upstream.subscribe(_getSubject())
    }
  }

  public struct MakeConnectable<Upstream: Publisher>: ConnectablePublisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    private let _inner: Publishers.Multicast<Upstream, PassthroughSubject<Output, Failure>>

    public init(upstream: Upstream) {
      self._inner = Publishers.Multicast(upstream: upstream) { PassthroughSubject<Output, Failure>() }
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      _inner.receive(subscriber: subscriber)
    }

    public func connect() -> Cancellable {
      return _inner.connect()
    }
  }

  public final class Share<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    private let _inner: Publishers.Autoconnect<Publishers.Multicast<Upstream, PassthroughSubject<Output, Failure>>>

    public init(upstream: Upstream) {
      self.upstream = upstream
      let mc = Publishers.Multicast(upstream: upstream) { PassthroughSubject<Output, Failure>() }
      self._inner = Publishers.Autoconnect(upstream: mc)
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      _inner.receive(subscriber: subscriber)
    }
  }

  public struct HandleEvents<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public var receiveSubscription: ((Subscription) -> Void)?
    public var receiveOutput: ((Upstream.Output) -> Void)?
    public var receiveCompletion: ((Subscribers.Completion<Upstream.Failure>) -> Void)?
    public var receiveCancel: (() -> Void)?
    public var receiveRequest: ((Subscribers.Demand) -> Void)?

    public init(
      upstream: Upstream,
      receiveSubscription: ((Subscription) -> Void)? = nil,
      receiveOutput: ((Upstream.Output) -> Void)? = nil,
      receiveCompletion: ((Subscribers.Completion<Upstream.Failure>) -> Void)? = nil,
      receiveCancel: (() -> Void)? = nil,
      receiveRequest: ((Subscribers.Demand) -> Void)? = nil
    ) {
      self.upstream = upstream
      self.receiveSubscription = receiveSubscription
      self.receiveOutput = receiveOutput
      self.receiveCompletion = receiveCompletion
      self.receiveCancel = receiveCancel
      self.receiveRequest = receiveRequest
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _HandleEventsInner(
        downstream: subscriber,
        receiveSubscription: receiveSubscription,
        receiveOutput: receiveOutput,
        receiveCompletion: receiveCompletion,
        receiveCancel: receiveCancel,
        receiveRequest: receiveRequest
      )
      upstream.receive(subscriber: inner)
    }
  }

  public struct Print<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let prefix: String

    public init(upstream: Upstream, prefix: String) {
      self.upstream = upstream
      self.prefix = prefix
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let pfx = prefix.isEmpty ? "" : "\(prefix): "
      let wrapped = Publishers.HandleEvents(
        upstream: upstream,
        receiveSubscription: { Swift.print("\(pfx)receive subscription: (\($0))") },
        receiveOutput: { Swift.print("\(pfx)receive value: (\($0))") },
        receiveCompletion: { Swift.print("\(pfx)receive completion: (\($0))") },
        receiveCancel: { Swift.print("\(pfx)receive cancel") },
        receiveRequest: { Swift.print("\(pfx)request \($0)") }
      )
      wrapped.receive(subscriber: subscriber)
    }
  }
}

private final class _AutoconnectSub<Upstream: ConnectablePublisher, Downstream: Subscriber>: Subscriber, Subscription
  where Upstream.Output == Downstream.Input, Upstream.Failure == Downstream.Failure
{
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _parent: Publishers.Autoconnect<Upstream>?
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private var _finished = false

  init(parent: Publishers.Autoconnect<Upstream>, downstream: Downstream) {
    self._parent = parent
    self._downstream = downstream
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_finished, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds { d.receive(subscription: self) } else { subscription.cancel() }
  }

  func request(_ demand: Subscribers.Demand) {
    let up = _lock.withLock { _upstream }
    up?.request(demand)
  }

  func receive(_ input: Downstream.Input) -> Subscribers.Demand {
    let ds = _lock.withLock { _finished ? nil : _downstream }
    return ds?.receive(input) ?? .none
  }

  func receive(completion: Subscribers.Completion<Downstream.Failure>) {
    let dropped: (Downstream?, Subscription?, Publishers.Autoconnect<Upstream>?) = _lock.withLock {
      if _finished { return (nil, nil, nil) }
      _finished = true
      let d = _downstream
      let u = _upstream
      let p = _parent
      _downstream = nil
      _upstream = nil
      _parent = nil
      return (d, u, p)
    }
    _ = dropped.1
    dropped.0?.receive(completion: completion)
    dropped.2?._decrement()
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?, Publishers.Autoconnect<Upstream>?) = _lock.withLock {
      if _finished { return (nil, nil, nil) }
      _finished = true
      let u = _upstream
      let d = _downstream
      let p = _parent
      _upstream = nil
      _downstream = nil
      _parent = nil
      return (u, d, p)
    }
    dropped.0?.cancel()
    _ = dropped.1
    dropped.2?._decrement()
  }
}

private final class _HandleEventsInner<Downstream: Subscriber>: Subscriber, Subscription {
  typealias Input = Downstream.Input
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _onSub: ((Subscription) -> Void)?
  private let _onOut: ((Input) -> Void)?
  private let _onComp: ((Subscribers.Completion<Failure>) -> Void)?
  private let _onCancel: (() -> Void)?
  private let _onReq: ((Subscribers.Demand) -> Void)?

  init(
    downstream: Downstream,
    receiveSubscription: ((Subscription) -> Void)?,
    receiveOutput: ((Input) -> Void)?,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)?,
    receiveCancel: (() -> Void)?,
    receiveRequest: ((Subscribers.Demand) -> Void)?
  ) {
    self._downstream = downstream
    self._onSub = receiveSubscription
    self._onOut = receiveOutput
    self._onComp = receiveCompletion
    self._onCancel = receiveCancel
    self._onReq = receiveRequest
  }

  func receive(subscription: Subscription) {
    _onSub?(subscription)
    let ds: Downstream? = _lock.withLock {
      guard _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds { d.receive(subscription: self) } else { subscription.cancel() }
  }

  func request(_ demand: Subscribers.Demand) {
    _onReq?(demand)
    let up = _lock.withLock { _upstream }
    up?.request(demand)
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    _onOut?(input)
    let ds = _lock.withLock { _downstream }
    return ds?.receive(input) ?? .none
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    _onComp?(completion)
    let dropped: (Downstream?, Subscription?) = _lock.withLock {
      let d = _downstream
      let u = _upstream
      _downstream = nil
      _upstream = nil
      return (d, u)
    }
    _ = dropped.1
    dropped.0?.receive(completion: completion)
  }

  func cancel() {
    let dropped: (Subscription?, Downstream?) = _lock.withLock {
      let u = _upstream
      let d = _downstream
      _upstream = nil
      _downstream = nil
      return (u, d)
    }
    _onCancel?()
    dropped.0?.cancel()
    _ = dropped.1
  }
}

extension ConnectablePublisher {
  public func autoconnect() -> Publishers.Autoconnect<Self> {
    return Publishers.Autoconnect(upstream: self)
  }
}

extension Publisher {
  public func multicast<S: Subject>(
    _ createSubject: @escaping () -> S
  ) -> Publishers.Multicast<Self, S>
    where S.Output == Output, S.Failure == Failure
  {
    return Publishers.Multicast(upstream: self, createSubject: createSubject)
  }

  public func multicast<S: Subject>(subject: S) -> Publishers.Multicast<Self, S>
    where S.Output == Output, S.Failure == Failure
  {
    return Publishers.Multicast(upstream: self) { subject }
  }

  public func share() -> Publishers.Share<Self> {
    return Publishers.Share(upstream: self)
  }

  public func makeConnectable() -> Publishers.MakeConnectable<Self> {
    return Publishers.MakeConnectable(upstream: self)
  }

  public func handleEvents(
    receiveSubscription: ((Subscription) -> Void)? = nil,
    receiveOutput: ((Output) -> Void)? = nil,
    receiveCompletion: ((Subscribers.Completion<Failure>) -> Void)? = nil,
    receiveCancel: (() -> Void)? = nil,
    receiveRequest: ((Subscribers.Demand) -> Void)? = nil
  ) -> Publishers.HandleEvents<Self> {
    return Publishers.HandleEvents(
      upstream: self,
      receiveSubscription: receiveSubscription,
      receiveOutput: receiveOutput,
      receiveCompletion: receiveCompletion,
      receiveCancel: receiveCancel,
      receiveRequest: receiveRequest
    )
  }

  public func print(_ prefix: String = "") -> Publishers.Print<Self> {
    return Publishers.Print(upstream: self, prefix: prefix)
  }
}

/* --- Publishers.FlatMap, SwitchToLatest, MapError, ReplaceError, SetFailureType --- */

extension Publishers {
  public struct FlatMap<NewPublisher: Publisher, Upstream: Publisher>: Publisher
    where NewPublisher.Failure == Upstream.Failure
  {
    public typealias Output = NewPublisher.Output
    public typealias Failure = Upstream.Failure

    public let upstream: Upstream
    public let maxPublishers: Subscribers.Demand
    public let transform: (Upstream.Output) -> NewPublisher

    public init(
      upstream: Upstream,
      maxPublishers: Subscribers.Demand,
      transform: @escaping (Upstream.Output) -> NewPublisher
    ) {
      self.upstream = upstream
      self.maxPublishers = maxPublishers
      self.transform = transform
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _FlatMapInner<Upstream.Output, NewPublisher, S>(
        downstream: subscriber,
        maxPublishers: maxPublishers,
        transform: transform
      )
      upstream.receive(subscriber: inner)
    }
  }

  public struct SwitchToLatest<P: Publisher, Upstream: Publisher>: Publisher
    where Upstream.Output == P, Upstream.Failure == P.Failure
  {
    public typealias Output = P.Output
    public typealias Failure = P.Failure

    public let upstream: Upstream

    public init(upstream: Upstream) {
      self.upstream = upstream
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let inner = _SwitchToLatestInner<P, S>(downstream: subscriber)
      upstream.receive(subscriber: inner)
    }
  }

  public struct MapError<Upstream: Publisher, Failure: Error>: Publisher {
    public typealias Output = Upstream.Output
    public let upstream: Upstream
    public let transform: (Upstream.Failure) -> Failure

    public init(upstream: Upstream, transform: @escaping (Upstream.Failure) -> Failure) {
      self.upstream = upstream
      self.transform = transform
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let fn = transform
      let sub = AnySubscriber<Upstream.Output, Upstream.Failure>(
        receiveSubscription: { subscriber.receive(subscription: $0) },
        receiveValue: { subscriber.receive($0) },
        receiveCompletion: { comp in
          switch comp {
          case .finished:
            subscriber.receive(completion: .finished)
          case .failure(let err):
            subscriber.receive(completion: .failure(fn(err)))
          }
        }
      )
      upstream.receive(subscriber: sub)
    }
  }

  public struct ReplaceError<Upstream: Publisher>: Publisher {
    public typealias Output = Upstream.Output
    public typealias Failure = Never
    public let upstream: Upstream
    public let output: Upstream.Output

    public init(upstream: Upstream, output: Upstream.Output) {
      self.upstream = upstream
      self.output = output
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Never
    {
      let fallback = output
      let sub = AnySubscriber<Upstream.Output, Upstream.Failure>(
        receiveSubscription: { subscriber.receive(subscription: $0) },
        receiveValue: { subscriber.receive($0) },
        receiveCompletion: { comp in
          switch comp {
          case .finished:
            subscriber.receive(completion: .finished)
          case .failure:
            _ = subscriber.receive(fallback)
            subscriber.receive(completion: .finished)
          }
        }
      )
      upstream.receive(subscriber: sub)
    }
  }

  public struct SetFailureType<Upstream: Publisher, Failure: Error>: Publisher
    where Upstream.Failure == Never
  {
    public typealias Output = Upstream.Output
    public let upstream: Upstream

    public init(upstream: Upstream) {
      self.upstream = upstream
    }

    public func receive<S: Subscriber>(subscriber: S)
      where S.Input == Output, S.Failure == Failure
    {
      let sub = AnySubscriber<Upstream.Output, Never>(
        receiveSubscription: { subscriber.receive(subscription: $0) },
        receiveValue: { subscriber.receive($0) },
        receiveCompletion: { _ in subscriber.receive(completion: .finished) }
      )
      upstream.receive(subscriber: sub)
    }
  }
}

private final class _FlatMapInner<Input, NewPublisher: Publisher, Downstream: Subscriber>: Subscriber, Subscription
  where NewPublisher.Output == Downstream.Input, NewPublisher.Failure == Downstream.Failure
{
  typealias Failure = Downstream.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private let _maxPublishers: Subscribers.Demand
  private let _transform: (Input) -> NewPublisher
  private var _innerSubs: [CombineIdentifier: Subscription] = [:]
  private var _pendingInnerCount: Int = 0
  private var _demand: Subscribers.Demand = .none
  private var _outerFinished = false
  private var _cancelled = false

  init(
    downstream: Downstream,
    maxPublishers: Subscribers.Demand,
    transform: @escaping (Input) -> NewPublisher
  ) {
    self._downstream = downstream
    self._maxPublishers = maxPublishers
    self._transform = transform
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds {
      d.receive(subscription: self)
      subscription.request(_maxPublishers)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let subs: [Subscription] = _lock.withLock {
      if _cancelled { return [] }
      _demand += demand
      return Array(_innerSubs.values)
    }
    for s in subs { s.request(demand) }
  }

  func receive(_ input: Input) -> Subscribers.Demand {
    let active: Bool = _lock.withLock {
      if _cancelled { return false }
      _pendingInnerCount += 1
      return true
    }
    guard active else { return .none }
    let child = _transform(input)
    let id = CombineIdentifier()
    let sub = AnySubscriber<NewPublisher.Output, NewPublisher.Failure>(
      receiveSubscription: { [weak self] s in self?._innerSub(s, id: id) },
      receiveValue: { [weak self] v in self?._innerVal(v) ?? .none },
      receiveCompletion: { [weak self] c in self?._innerComp(c, id: id) }
    )
    child.receive(subscriber: sub)
    return .none
  }

  private func _innerSub(_ s: Subscription, id: CombineIdentifier) {
    let (cancelNow, req): (Bool, Subscribers.Demand) = _lock.withLock {
      if _cancelled { return (true, .none) }
      _innerSubs[id] = s
      return (false, _demand)
    }
    if cancelNow { s.cancel() } else if req > 0 { s.request(req) }
  }

  private func _innerVal(_ v: NewPublisher.Output) -> Subscribers.Demand {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, let d = _downstream else { return nil }
      if _demand > 0 { _demand -= 1 }
      return d
    }
    guard let d = ds else { return .none }
    let more = d.receive(v)
    if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    return more
  }

  private func _innerComp(_ comp: Subscribers.Completion<Failure>, id: CombineIdentifier) {
    switch comp {
    case .failure(let err):
      let dropped: (Downstream?, [Subscription], Subscription?) = _lock.withLock {
        if _cancelled { return (nil, [], nil) }
        _cancelled = true
        let d = _downstream
        _downstream = nil
        let finishedSub = _innerSubs.removeValue(forKey: id)
        var list = Array(_innerSubs.values)
        _innerSubs.removeAll()
        _pendingInnerCount = 0
        if let u = _upstream { list.append(u); _upstream = nil }
        return (d, list, finishedSub)
      }
      _ = dropped.2
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, Subscription?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil, nil) }
        let removed = _innerSubs.removeValue(forKey: id)
        if _pendingInnerCount > 0 { _pendingInnerCount -= 1 }
        if _outerFinished && _pendingInnerCount == 0 && _innerSubs.isEmpty {
          _cancelled = true
          let d = _downstream
          let u = _upstream
          _downstream = nil
          _upstream = nil
          return (d, u, removed)
        }
        return (nil, _upstream, removed)
      }
      _ = dropped.2
      if let d = dropped.0 {
        _ = dropped.1
        d.receive(completion: .finished)
      } else if _maxPublishers != .unlimited {
        dropped.1?.request(.max(1))
      }
    }
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    switch completion {
    case .failure(let err):
      let dropped: (Downstream?, [Subscription], Subscription?) = _lock.withLock {
        if _cancelled { return (nil, [], nil) }
        _cancelled = true
        let d = _downstream
        let u = _upstream
        _downstream = nil
        _upstream = nil
        let list = Array(_innerSubs.values)
        _innerSubs.removeAll()
        _pendingInnerCount = 0
        return (d, list, u)
      }
      _ = dropped.2
      for s in dropped.1 { s.cancel() }
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        _outerFinished = true
        let u = _upstream
        _upstream = nil
        if _pendingInnerCount == 0 && _innerSubs.isEmpty {
          _cancelled = true
          let d = _downstream
          _downstream = nil
          return (d, u)
        }
        return (nil, u)
      }
      _ = dropped.1
      dropped.0?.receive(completion: .finished)
    }
  }

  func cancel() {
    let dropped: ([Subscription], Downstream?) = _lock.withLock {
      _cancelled = true
      let d = _downstream
      _downstream = nil
      var list = Array(_innerSubs.values)
      _innerSubs.removeAll()
      _pendingInnerCount = 0
      if let u = _upstream { list.append(u); _upstream = nil }
      return (list, d)
    }
    for s in dropped.0 { s.cancel() }
    _ = dropped.1
  }
}

private final class _SwitchToLatestInner<P: Publisher, Downstream: Subscriber>: Subscriber, Subscription
  where P.Output == Downstream.Input, P.Failure == Downstream.Failure
{
  typealias Input = P
  typealias Failure = P.Failure
  let combineIdentifier = CombineIdentifier()
  private let _lock = _CombineLock()
  private var _downstream: Downstream?
  private var _upstream: Subscription?
  private var _currentInner: Subscription?
  private var _currentToken: UInt64 = 0
  private var _hasActiveInner = false
  private var _demand: Subscribers.Demand = .none
  private var _outerFinished = false
  private var _cancelled = false

  init(downstream: Downstream) {
    self._downstream = downstream
  }

  func receive(subscription: Subscription) {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _upstream == nil else { return nil }
      _upstream = subscription
      return _downstream
    }
    if let d = ds {
      d.receive(subscription: self)
      subscription.request(.unlimited)
    } else {
      subscription.cancel()
    }
  }

  func request(_ demand: Subscribers.Demand) {
    guard demand > 0 else { return }
    let cur: Subscription? = _lock.withLock {
      if _cancelled { return nil }
      _demand += demand
      return _currentInner
    }
    cur?.request(demand)
  }

  func receive(_ input: P) -> Subscribers.Demand {
    let (oldSub, token): (Subscription?, UInt64) = _lock.withLock {
      if _cancelled { return (nil, 0) }
      _currentToken &+= 1
      if _currentToken == 0 { _currentToken = 1 }
      let prev = _currentInner
      _currentInner = nil
      _hasActiveInner = true
      return (prev, _currentToken)
    }
    guard token != 0 else { return .none }
    oldSub?.cancel()
    let sub = AnySubscriber<P.Output, P.Failure>(
      receiveSubscription: { [weak self] s in self?._innerSub(s, token: token) },
      receiveValue: { [weak self] v in self?._innerVal(v, token: token) ?? .none },
      receiveCompletion: { [weak self] c in self?._innerComp(c, token: token) }
    )
    input.receive(subscriber: sub)
    return .none
  }

  private func _innerSub(_ s: Subscription, token: UInt64) {
    let (cancelNow, req): (Bool, Subscribers.Demand) = _lock.withLock {
      if _cancelled || _currentToken != token { return (true, .none) }
      _currentInner = s
      return (false, _demand)
    }
    if cancelNow { s.cancel() } else if req > 0 { s.request(req) }
  }

  private func _innerVal(_ v: P.Output, token: UInt64) -> Subscribers.Demand {
    let ds: Downstream? = _lock.withLock {
      guard !_cancelled, _currentToken == token, let d = _downstream else { return nil }
      if _demand > 0 { _demand -= 1 }
      return d
    }
    guard let d = ds else { return .none }
    let more = d.receive(v)
    if more > 0 { _lock.withLock { if !_cancelled { _demand += more } } }
    return more
  }

  private func _innerComp(_ comp: Subscribers.Completion<Failure>, token: UInt64) {
    switch comp {
    case .failure(let err):
      let dropped: (Downstream?, Subscription?, Subscription?) = _lock.withLock {
        if _cancelled || _currentToken != token { return (nil, nil, nil) }
        _cancelled = true
        _hasActiveInner = false
        let d = _downstream
        let u = _upstream
        let c = _currentInner
        _downstream = nil
        _upstream = nil
        _currentInner = nil
        return (d, u, c)
      }
      _ = dropped.2
      dropped.1?.cancel()
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, Subscription?) = _lock.withLock {
        if _cancelled || _currentToken != token { return (nil, nil) }
        let c = _currentInner
        _currentInner = nil
        _hasActiveInner = false
        if _outerFinished {
          _cancelled = true
          let d = _downstream
          _downstream = nil
          return (d, c)
        }
        return (nil, c)
      }
      _ = dropped.1
      dropped.0?.receive(completion: .finished)
    }
  }

  func receive(completion: Subscribers.Completion<Failure>) {
    switch completion {
    case .failure(let err):
      let dropped: (Downstream?, Subscription?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil, nil) }
        _cancelled = true
        _hasActiveInner = false
        let d = _downstream
        let c = _currentInner
        let u = _upstream
        _downstream = nil
        _upstream = nil
        _currentInner = nil
        return (d, c, u)
      }
      _ = dropped.2
      dropped.1?.cancel()
      dropped.0?.receive(completion: .failure(err))
    case .finished:
      let dropped: (Downstream?, Subscription?) = _lock.withLock {
        if _cancelled { return (nil, nil) }
        _outerFinished = true
        let u = _upstream
        _upstream = nil
        if !_hasActiveInner && _currentInner == nil {
          _cancelled = true
          let d = _downstream
          _downstream = nil
          return (d, u)
        }
        return (nil, u)
      }
      _ = dropped.1
      dropped.0?.receive(completion: .finished)
    }
  }

  func cancel() {
    let dropped: (Subscription?, Subscription?, Downstream?) = _lock.withLock {
      _cancelled = true
      _hasActiveInner = false
      let d = _downstream
      let u = _upstream
      let c = _currentInner
      _downstream = nil
      _upstream = nil
      _currentInner = nil
      return (u, c, d)
    }
    dropped.0?.cancel()
    dropped.1?.cancel()
    _ = dropped.2
  }
}

extension Publisher {
  public func flatMap<T, P: Publisher>(
    maxPublishers: Subscribers.Demand = .unlimited,
    _ transform: @escaping (Output) -> P
  ) -> Publishers.FlatMap<P, Self>
    where T == P.Output, Self.Failure == P.Failure
  {
    return Publishers.FlatMap(upstream: self, maxPublishers: maxPublishers, transform: transform)
  }

  public func switchToLatest() -> Publishers.SwitchToLatest<Output, Self>
    where Output: Publisher, Output.Failure == Failure
  {
    return Publishers.SwitchToLatest(upstream: self)
  }

  public func mapError<E: Error>(_ transform: @escaping (Failure) -> E) -> Publishers.MapError<Self, E> {
    return Publishers.MapError(upstream: self, transform: transform)
  }

  public func replaceError(with output: Output) -> Publishers.ReplaceError<Self> {
    return Publishers.ReplaceError(upstream: self, output: output)
  }
}

extension Publisher where Failure == Never {
  public func setFailureType<E: Error>(to failureType: E.Type) -> Publishers.SetFailureType<Self, E> {
    return Publishers.SetFailureType(upstream: self)
  }
}

/* --- AsyncPublisher (Swift Concurrency Bridge for Failure == Never) --- */

private let kAsyncRingCap = 64

private final class _AsyncPubBuffer<Element>: @unchecked Sendable {
  private let _lock = _CombineLock()
  private var _subscription: Subscription?
  private var _ring: [Element?] = Array(repeating: nil, count: kAsyncRingCap)
  private var _head: Int = 0
  private var _count: Int = 0
  private var _waiter: CheckedContinuation<Element?, Never>?
  private var _finished = false

  func onSubscription(_ sub: Subscription) {
    let shouldCancel: Bool = _lock.withLock {
      if _finished || _subscription != nil { return true }
      _subscription = sub
      return false
    }
    if shouldCancel {
      sub.cancel()
    } else {
      sub.request(.max(kAsyncRingCap))
    }
  }

  func onValue(_ val: Element) -> Subscribers.Demand {
    var dropped: Element?
    let (waiter, replenish): (CheckedContinuation<Element?, Never>?, Bool) = _lock.withLock {
      if _finished { return (nil, false) }
      if let cont = _waiter {
        _waiter = nil
        return (cont, true)
      }
      if _count < kAsyncRingCap {
        let tail = (_head + _count) % kAsyncRingCap
        _ring[tail] = val
        _count += 1
        return (nil, false)
      }
      /* Upstream ignored backpressure: drop oldest element to stay strictly bounded. */
      dropped = _ring[_head]
      _ring[_head] = val
      _head = (_head + 1) % kAsyncRingCap
      return (nil, false)
    }
    _ = dropped
    if let cont = waiter {
      cont.resume(returning: val)
    }
    return replenish ? .max(1) : .none
  }

  func onFinish() {
    let dropped: (Subscription?, CheckedContinuation<Element?, Never>?) = _lock.withLock {
      if _finished { return (nil, nil) }
      _finished = true
      let sub = _subscription
      _subscription = nil
      let cont = _waiter
      _waiter = nil
      return (sub, cont)
    }
    _ = dropped.0
    dropped.1?.resume(returning: nil)
  }

  func cancel() {
    let dropped: (Subscription?, CheckedContinuation<Element?, Never>?, [Element?]) = _lock.withLock {
      if _finished && _subscription == nil && _waiter == nil && _count == 0 {
        return (nil, nil, [])
      }
      _finished = true
      let s = _subscription
      _subscription = nil
      let w = _waiter
      _waiter = nil
      let oldRing = _ring
      _ring = Array(repeating: nil, count: kAsyncRingCap)
      _head = 0
      _count = 0
      return (s, w, oldRing)
    }
    dropped.0?.cancel()
    dropped.1?.resume(returning: nil)
    _ = dropped.2
  }

  func next() async -> Element? {
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (cont: CheckedContinuation<Element?, Never>) in
        let (resumeNow, elem, requestSub): (Bool, Element?, Subscription?) = _lock.withLock {
          if _count > 0 {
            let item = _ring[_head]
            _ring[_head] = nil
            _head = (_head + 1) % kAsyncRingCap
            _count -= 1
            return (true, item, _subscription)
          }
          if _finished || _waiter != nil {
            return (true, nil, nil)
          }
          _waiter = cont
          return (false, nil, nil)
        }
        requestSub?.request(.max(1))
        if resumeNow {
          cont.resume(returning: elem)
        }
      }
    } onCancel: { [weak self] in
      self?.cancel()
    }
  }
}

private final class _AsyncIterOwner<Element>: @unchecked Sendable {
  let buffer: _AsyncPubBuffer<Element>

  init(buffer: _AsyncPubBuffer<Element>) {
    self.buffer = buffer
  }

  deinit {
    buffer.cancel()
  }
}

public struct AsyncPublisher<P: Publisher>: AsyncSequence where P.Failure == Never {
  public typealias Element = P.Output

  private let _publisher: P

  public init(_ publisher: P) {
    self._publisher = publisher
  }

  public struct Iterator: AsyncIteratorProtocol {
    private let _owner: _AsyncIterOwner<P.Output>

    fileprivate init(publisher: P) {
      let buf = _AsyncPubBuffer<P.Output>()
      self._owner = _AsyncIterOwner(buffer: buf)
      let sub = AnySubscriber<P.Output, Never>(
        receiveSubscription: { [weak buf] s in
          if let b = buf { b.onSubscription(s) } else { s.cancel() }
        },
        receiveValue: { [weak buf] v in buf?.onValue(v) ?? .none },
        receiveCompletion: { [weak buf] _ in buf?.onFinish() }
      )
      publisher.receive(subscriber: sub)
    }

    public mutating func next() async -> P.Output? {
      return await _owner.buffer.next()
    }
  }

  public func makeAsyncIterator() -> Iterator {
    return Iterator(publisher: _publisher)
  }
}

extension Publisher where Failure == Never {
  public var values: AsyncPublisher<Self> {
    return AsyncPublisher(self)
  }
}
