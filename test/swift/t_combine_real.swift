/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Host clean-room unit and concurrency stress test suite compiled directly
 * against our Combine.framework sources (CombineCore.swift + CombinePublishers.swift).
 */

import Combine
import Darwin
import Dispatch

private var gPassed = 0
private var gFailed = 0

private func check(_ cond: Bool, _ msg: String) {
  if cond {
    gPassed += 1
  } else {
    gFailed += 1
    fputs("FAIL: \(msg)\n", stderr)
  }
}

private enum TestErr: Error, Equatable {
  case boom
  case other
}

private final class TestModel: ObservableObject {
  @Published var count: Int = 10
  @Published var label: String = "init"
}

private struct BoxItem {
  let x: Int
  let name: String
}

private final class VirtualScheduler: Scheduler {
  struct SchedulerTimeType: Strideable, Comparable {
    var nanos: Int64
    init(_ nanos: Int64) { self.nanos = nanos }
    func distance(to other: SchedulerTimeType) -> Stride { return Stride(other.nanos - nanos) }
    func advanced(by n: Stride) -> SchedulerTimeType { return SchedulerTimeType(nanos + n.nanos) }
    static func < (lhs: SchedulerTimeType, rhs: SchedulerTimeType) -> Bool { return lhs.nanos < rhs.nanos }
  }

  struct Stride: SchedulerTimeIntervalConvertible, Comparable, SignedNumeric, ExpressibleByFloatLiteral {
    var nanos: Int64
    var magnitude: Int64 { return abs(nanos) }
    init(_ nanos: Int64) { self.nanos = nanos }
    init(integerLiteral value: Int64) { self.nanos = value * 1_000_000_000 }
    init(floatLiteral value: Double) { self.nanos = Int64(value * 1_000_000_000.0) }
    init?<T: BinaryInteger>(exactly source: T) {
      guard let v = Int64(exactly: source) else { return nil }
      self.nanos = v
    }
    static func seconds(_ s: Int) -> Stride { return Stride(Int64(s) * 1_000_000_000) }
    static func seconds(_ s: Double) -> Stride { return Stride(Int64(s * 1_000_000_000.0)) }
    static func milliseconds(_ ms: Int) -> Stride { return Stride(Int64(ms) * 1_000_000) }
    static func microseconds(_ us: Int) -> Stride { return Stride(Int64(us) * 1_000) }
    static func nanoseconds(_ ns: Int) -> Stride { return Stride(Int64(ns)) }
    static func < (lhs: Stride, rhs: Stride) -> Bool { return lhs.nanos < rhs.nanos }
    static func + (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.nanos + rhs.nanos) }
    static func - (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.nanos - rhs.nanos) }
    static func * (lhs: Stride, rhs: Stride) -> Stride { return Stride(lhs.nanos * rhs.nanos) }
    static func *= (lhs: inout Stride, rhs: Stride) { lhs = lhs * rhs }
  }

  typealias SchedulerOptions = Never

  private var _now: Int64 = 0
  private var _tasks: [(due: Int64, seq: Int, action: () -> Void)] = []
  private var _seq: Int = 0

  var now: SchedulerTimeType { return SchedulerTimeType(_now) }
  var minimumTolerance: Stride { return .nanoseconds(0) }

  func schedule(options: Never?, _ action: @escaping () -> Void) {
    _seq += 1
    _tasks.append((_now, _seq, action))
  }

  func schedule(
    after date: SchedulerTimeType,
    tolerance: Stride,
    options: Never?,
    _ action: @escaping () -> Void
  ) {
    _ = tolerance
    _seq += 1
    _tasks.append((date.nanos, _seq, action))
  }

  func schedule(
    after date: SchedulerTimeType,
    interval: Stride,
    tolerance: Stride,
    options: Never?,
    _ action: @escaping () -> Void
  ) -> Cancellable {
    var alive = true
    func enqueue(_ at: Int64) {
      _seq += 1
      _tasks.append((at, _seq, {
        guard alive else { return }
        action()
        if alive { enqueue(at + max(1, interval.nanos)) }
      }))
    }
    enqueue(date.nanos)
    return AnyCancellable { alive = false }
  }

  func advance(by delta: Stride) {
    let target = _now + delta.nanos
    while true {
      _tasks.sort { ($0.due, $0.seq) < ($1.due, $1.seq) }
      guard let first = _tasks.first, first.due <= target else { break }
      _tasks.removeFirst()
      _now = max(_now, first.due)
      first.action()
    }
    _now = target
  }
}

private func testSubjectsAndCancel() {
  let passthrough = PassthroughSubject<Int, TestErr>()
  var gotA: [Int] = []
  var compA: Subscribers.Completion<TestErr>?
  let c1 = passthrough.sink(
    receiveCompletion: { compA = $0 },
    receiveValue: { gotA.append($0) }
  )
  passthrough.send(1)
  passthrough.send(2)
  check(gotA == [1, 2], "PassthroughSubject delivers sent values")
  c1.cancel()
  passthrough.send(3)
  check(gotA == [1, 2], "PassthroughSubject stops after cancel")
  check(compA == nil, "Cancelled sink receives no completion")

  var gotB: [Int] = []
  var compB: Subscribers.Completion<TestErr>?
  var bag = Set<AnyCancellable>()
  passthrough.sink(
    receiveCompletion: { compB = $0 },
    receiveValue: { gotB.append($0) }
  ).store(in: &bag)
  passthrough.send(4)
  passthrough.send(completion: .failure(.boom))
  passthrough.send(5)
  check(gotB == [4], "PassthroughSubject ignores sends after completion")
  check(compB == .failure(.boom), "PassthroughSubject forwards failure completion")

  var lateComp: Subscribers.Completion<TestErr>?
  _ = passthrough.sink(receiveCompletion: { lateComp = $0 }, receiveValue: { _ in })
  check(lateComp == .failure(.boom), "Late subscriber immediately receives terminal completion")

  /* Re-entrant cancel inside receive(_:) must not deadlock. */
  let reentrant = PassthroughSubject<Int, Never>()
  var reC: AnyCancellable?
  var reVals: [Int] = []
  reC = reentrant.sink { v in
    reVals.append(v)
    if v == 1 {
      reC?.cancel()
    }
  }
  reentrant.send(1)
  reentrant.send(2)
  check(reVals == [1], "Re-entrant cancel inside sink does not deadlock and halts delivery")

  /* CurrentValueSubject */
  let cvs = CurrentValueSubject<String, Never>("start")
  var cvsVals: [String] = []
  var listBag: [AnyCancellable] = []
  cvs.sink { cvsVals.append($0) }.store(in: &listBag)
  check(cvsVals == ["start"], "CurrentValueSubject replays initial value")
  cvs.value = "next"
  cvs.send("final")
  check(cvsVals == ["start", "next", "final"], "CurrentValueSubject delivers updates")
  check(cvs.value == "final", "CurrentValueSubject.value tracks latest")

  /* AnyCancellable cancel-on-deinit and idempotent double-cancel */
  var cancelCount = 0
  do {
    let ac = AnyCancellable { cancelCount += 1 }
    _ = ac
  }
  check(cancelCount == 1, "AnyCancellable cancels exactly once on deinit")
  let ac2 = AnyCancellable { cancelCount += 1 }
  ac2.cancel()
  ac2.cancel()
  check(cancelCount == 2, "AnyCancellable double cancel is idempotent")
}

private func testPublishedAndObservableObject() {
  let model = TestModel()
  var willChangeCount = 0
  var seenDuringWillChange: [Int] = []
  var publishedValues: [Int] = []
  var bag = Set<AnyCancellable>()

  model.objectWillChange.sink {
    willChangeCount += 1
    seenDuringWillChange.append(model.count)
  }.store(in: &bag)

  model.$count.sink { v in
    publishedValues.append(v)
  }.store(in: &bag)

  check(publishedValues == [10], "@Published replays initial value")
  model.count = 20
  model.count = 30
  model.label = "updated"

  check(willChangeCount == 3, "ObservableObject objectWillChange fires for every @Published mutation")
  check(seenDuringWillChange == [10, 20, 30], "objectWillChange fires BEFORE backing value mutates")
  check(publishedValues == [10, 20, 30], "@Published publisher emits updated values")
  check(model.count == 30 && model.label == "updated", "@Published stores new values")

  let src = PassthroughSubject<Int, Never>()
  let cAssign = src.assign(to: \.count, on: model)
  src.send(99)
  check(model.count == 99, "Publisher.assign(to:on:) updates target property")
  cAssign.cancel()
}

private func testOperators() {
  var bag = Set<AnyCancellable>()

  /* map, MapKeyPath, compactMap, filter, dropFirst, drop(while:), removeDuplicates */
  var out1: [Int] = []
  [1, 1, 2, 2, 3, 4, 4, 5].publisher
    .dropFirst(1)
    .removeDuplicates()
    .filter { $0 % 2 == 0 }
    .map { $0 * 10 }
    .sink { out1.append($0) }
    .store(in: &bag)
  check(out1 == [20, 40], "dropFirst + removeDuplicates + filter + map pipeline")

  var outKP: [String] = []
  [BoxItem(x: 1, name: "a"), BoxItem(x: 2, name: "b")].publisher
    .map(\.name)
    .sink { outKP.append($0) }
    .store(in: &bag)
  check(outKP == ["a", "b"], "Publishers.MapKeyPath extracts property")

  var outCM: [Int] = []
  ["1", "bad", "42"].publisher
    .compactMap { Int($0) }
    .sink { outCM.append($0) }
    .store(in: &bag)
  check(outCM == [1, 42], "Publishers.CompactMap drops nils")

  var outDropWhile: [Int] = []
  [1, 2, 5, 2, 6].publisher
    .drop(while: { $0 < 5 })
    .sink { outDropWhile.append($0) }
    .store(in: &bag)
  check(outDropWhile == [5, 2, 6], "Publishers.DropWhile stops dropping once false")

  /* prepend / append (Concatenate + Sequence) */
  var outCat: [Int] = []
  Just(3)
    .prepend(1, 2)
    .append(4, 5)
    .sink { outCat.append($0) }
    .store(in: &bag)
  check(outCat == [1, 2, 3, 4, 5], "Just + prepend + append Concatenate pipeline")

  /* Merge .. Merge6 + MergeMany */
  let m1 = PassthroughSubject<Int, Never>()
  let m2 = PassthroughSubject<Int, Never>()
  let m3 = PassthroughSubject<Int, Never>()
  let m4 = PassthroughSubject<Int, Never>()
  let m5 = PassthroughSubject<Int, Never>()
  let m6 = PassthroughSubject<Int, Never>()
  var merged: [Int] = []
  m1.merge(with: m2).merge(with: m3).merge(with: m4).merge(with: m5).merge(with: m6)
    .sink { merged.append($0) }
    .store(in: &bag)
  m1.send(1); m3.send(3); m6.send(6); m2.send(2); m5.send(5); m4.send(4)
  check(merged == [1, 3, 6, 2, 5, 4], "Merge through Merge6 delivers all upstreams")

  var mergedMany: [Int] = []
  Publishers.MergeMany([Just(10), Just(20), Just(30)])
    .sink { mergedMany.append($0) }
    .store(in: &bag)
  check(mergedMany == [10, 20, 30], "Publishers.MergeMany delivers sequence of publishers")

  /* CombineLatest & CombineLatest3 */
  let clA = PassthroughSubject<Int, Never>()
  let clB = PassthroughSubject<String, Never>()
  let clC = PassthroughSubject<Bool, Never>()
  var cl2Out: [(Int, String)] = []
  var cl3Out: [(Int, String, Bool)] = []
  clA.combineLatest(clB).sink { cl2Out.append($0) }.store(in: &bag)
  clA.combineLatest(clB, clC).sink { cl3Out.append($0) }.store(in: &bag)
  clA.send(1)
  check(cl2Out.isEmpty && cl3Out.isEmpty, "CombineLatest waits until all upstreams emit")
  clB.send("x")
  check(cl2Out.count == 1 && cl2Out[0].0 == 1 && cl2Out[0].1 == "x", "CombineLatest2 emits pair")
  clC.send(true)
  check(cl3Out.count == 1 && cl3Out[0].0 == 1 && cl3Out[0].1 == "x" && cl3Out[0].2 == true, "CombineLatest3 emits triple")
  clA.send(2)
  check(cl3Out.count == 2 && cl3Out[1].0 == 2 && cl3Out[1].1 == "x" && cl3Out[1].2 == true, "CombineLatest3 updates on upstream change")

  /* flatMap & switchToLatest */
  var fmOut: [Int] = []
  [1, 2].publisher
    .flatMap { [$0, $0 * 10].publisher }
    .sink { fmOut.append($0) }
    .store(in: &bag)
  check(fmOut == [1, 10, 2, 20], "Publishers.FlatMap flattens inner publishers")

  let outer = PassthroughSubject<PassthroughSubject<Int, Never>, Never>()
  var stlOut: [Int] = []
  outer.switchToLatest().sink { stlOut.append($0) }.store(in: &bag)
  let in1 = PassthroughSubject<Int, Never>()
  let in2 = PassthroughSubject<Int, Never>()
  outer.send(in1)
  in1.send(1)
  outer.send(in2)
  in1.send(999)
  in2.send(2)
  check(stlOut == [1, 2], "Publishers.SwitchToLatest cancels previous inner publisher")

  /* Future, Deferred, Empty, Fail, AnyPublisher, Autoconnect, HandleEvents */
  var futOut: [Int] = []
  var futDone = false
  let fut = Future<Int, Never> { promise in promise(.success(77)) }
  fut.eraseToAnyPublisher().sink(
    receiveCompletion: { _ in futDone = true },
    receiveValue: { futOut.append($0) }
  ).store(in: &bag)
  check(futOut == [77] && futDone, "Future + eraseToAnyPublisher delivers value and finishes")

  var defCalls = 0
  let defPub = Deferred { () -> Just<Int> in
    defCalls += 1
    return Just(defCalls)
  }
  var defVals: [Int] = []
  defPub.sink { defVals.append($0) }.store(in: &bag)
  defPub.sink { defVals.append($0) }.store(in: &bag)
  check(defVals == [1, 2], "Deferred creates fresh publisher per subscription")

  var failGot: TestErr?
  Fail<Int, TestErr>(error: .other).sink(
    receiveCompletion: { if case .failure(let e) = $0 { failGot = e } },
    receiveValue: { _ in }
  ).store(in: &bag)
  check(failGot == .other, "Fail delivers error immediately")

  var heEvents = 0
  let base = PassthroughSubject<Int, Never>()
  let shared = base.handleEvents(receiveOutput: { _ in heEvents += 1 }).share()
  var s1Vals: [Int] = []
  var s2Vals: [Int] = []
  let sc1 = shared.sink { s1Vals.append($0) }
  let sc2 = shared.sink { s2Vals.append($0) }
  base.send(5)
  check(heEvents == 1 && s1Vals == [5] && s2Vals == [5], "Share + Multicast + Autoconnect fans out once")
  sc1.cancel()
  sc2.cancel()
}

private func testSchedulerOperators() {
  let sched = VirtualScheduler()
  var bag = Set<AnyCancellable>()

  /* Debounce */
  let debSrc = PassthroughSubject<Int, Never>()
  var debOut: [Int] = []
  debSrc.debounce(for: .milliseconds(100), scheduler: sched)
    .sink { debOut.append($0) }
    .store(in: &bag)
  debSrc.send(1)
  sched.advance(by: .milliseconds(50))
  debSrc.send(2)
  sched.advance(by: .milliseconds(50))
  check(debOut.isEmpty, "Debounce resets window on rapid inputs")
  sched.advance(by: .milliseconds(60))
  check(debOut == [2], "Debounce emits latest after quiet window")

  /* Throttle */
  let thrSrc = PassthroughSubject<Int, Never>()
  var thrOut: [Int] = []
  thrSrc.throttle(for: .milliseconds(100), scheduler: sched, latest: true)
    .sink { thrOut.append($0) }
    .store(in: &bag)
  thrSrc.send(10)
  thrSrc.send(20)
  thrSrc.send(30)
  check(thrOut == [10], "Throttle emits leading value immediately")
  sched.advance(by: .milliseconds(100))
  check(thrOut == [10, 30], "Throttle(latest: true) emits latest buffered value at window end")

  /* ReceiveOn */
  let roSrc = PassthroughSubject<Int, Never>()
  var roOut: [Int] = []
  roSrc.receive(on: sched).sink { roOut.append($0) }.store(in: &bag)
  roSrc.send(7)
  check(roOut.isEmpty, "ReceiveOn defers delivery to scheduler")
  sched.advance(by: .milliseconds(1))
  check(roOut == [7], "ReceiveOn delivers on scheduled turn")
}

private func testAsyncPublisher() {
  let sem = DispatchSemaphore(value: 0)
  let subj = PassthroughSubject<Int, Never>()
  var collected: [Int] = []

  Task {
    for await v in subj.values {
      collected.append(v)
    }
    sem.signal()
  }

  DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(20)) {
    subj.send(11)
    subj.send(22)
    subj.send(33)
    subj.send(completion: .finished)
  }

  let waitRes = sem.wait(timeout: .now() + .seconds(5))
  check(waitRes == .success, "AsyncPublisher completes within timeout")
  check(collected == [11, 22, 33], "AsyncPublisher yields all sent values in order")
}

private func testConcurrentStress() {
  let subject = PassthroughSubject<Int, Never>()
  let cvs = CurrentValueSubject<Int, Never>(0)
  let model = TestModel()

  let lock = DispatchSemaphore(value: 1)
  var totalReceived = 0
  var modelChanges = 0

  let persistentA = subject.sink { _ in
    lock.wait()
    totalReceived += 1
    lock.signal()
  }
  let persistentB = model.objectWillChange.sink {
    lock.wait()
    modelChanges += 1
    lock.signal()
  }

  let group = DispatchGroup()
  let threads = 4
  let perThread = 500

  for t in 0..<threads {
    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      for i in 0..<perThread {
        let val = t * perThread + i
        let temp = subject.sink { _ in }
        subject.send(val)
        cvs.send(val)
        if i % 5 == 0 {
          model.count = val
        }
        temp.cancel()
      }
      group.leave()
    }
  }

  let res = group.wait(timeout: .now() + .seconds(15))
  persistentA.cancel()
  persistentB.cancel()

  check(res == .success, "4-thread concurrent send/cancel stress test finishes with zero deadlocks")
  check(totalReceived == threads * perThread, "4-thread PassthroughSubject delivered all \(threads * perThread) values (got \(totalReceived))")
  check(modelChanges == threads * (perThread / 5), "4-thread @Published delivered all \(threads * (perThread / 5)) objectWillChange notifications (got \(modelChanges))")
}

private final class SelfOwnedVM {
  var prop: Int = 0
  var bag = Set<AnyCancellable>()
  let onDeinit: () -> Void
  init(onDeinit: @escaping () -> Void) { self.onDeinit = onDeinit }
  deinit { onDeinit() }
}

private final class ManualDemandSub<T>: Subscriber {
  typealias Input = T
  typealias Failure = Never
  var subscription: Subscription?
  var values: [T] = []
  var completions: Int = 0

  func receive(subscription: Subscription) {
    self.subscription = subscription
  }

  func receive(_ input: T) -> Subscribers.Demand {
    values.append(input)
    return .none
  }

  func receive(completion: Subscribers.Completion<Never>) {
    _ = completion
    completions += 1
  }
}

private func testABIFrozenLayout() {
  /* Exact Apple ARM64 @frozen MemoryLayout & Demand bit-representation assertions. */
  check(MemoryLayout<Subscribers.Demand>.size == 8 && MemoryLayout<Subscribers.Demand>.stride == 8,
        "Subscribers.Demand size == 8")
  let unlimBits = unsafeBitCast(Subscribers.Demand.unlimited, to: UInt64.self)
  let noneBits = unsafeBitCast(Subscribers.Demand.none, to: UInt64.self)
  let max42Bits = unsafeBitCast(Subscribers.Demand.max(42), to: UInt64.self)
  check(unlimBits == 0x8000_0000_0000_0000,
        "Demand.unlimited raw bits == 0x8000000000000000 (got \(String(unlimBits, radix: 16)))")
  check(noneBits == 0 && max42Bits == 42, "Demand.none == 0 and Demand.max(42) == 42")
  check(Subscribers.Demand.unlimited.max == nil && Subscribers.Demand.max(7).max == 7,
        "Demand.max property matches bit encoding")
  check((Subscribers.Demand.max(Int.max) + 1) == .unlimited,
        "Demand addition overflow saturates to .unlimited")
  check(MemoryLayout<Subscribers.Completion<Never>>.size == 1,
        "Completion<Never> size == 1")
  check(MemoryLayout<Subscribers.Completion<TestErr>>.size == 1,
        "Completion<TestErr> size == 1")
  check(MemoryLayout<Subscribers.Completion<Error>>.size == 8,
        "Completion<Error> size == 8")
  check(MemoryLayout<AnyPublisher<Int, Never>>.size == 8,
        "AnyPublisher<Int, Never> size == 8")
  check(MemoryLayout<AnySubscriber<Int, Never>>.size == 64,
        "AnySubscriber<Int, Never> size == 64 (got \(MemoryLayout<AnySubscriber<Int, Never>>.size))")
  check(MemoryLayout<CombineIdentifier>.size == 8,
        "CombineIdentifier size == 8")
}

private func testDemandLifecycleAndConcurrencyEdges() {
  /* Self-retaining Assign completing when owner has zero external refs (no mutex self-deadlock). */
  var vmDeinitCount = 0
  let assignPub = PassthroughSubject<Int, Never>()
  var observedProp = 0
  do {
    let vm = SelfOwnedVM { vmDeinitCount += 1 }
    assignPub.assign(to: \.prop, on: vm).store(in: &vm.bag)
    assignPub.send(42)
    observedProp = vm.prop
  }
  check(observedProp == 42 && vmDeinitCount == 0, "vm stayed alive while Assign held strong ref")
  assignPub.send(completion: .finished)
  check(vmDeinitCount == 1, "Assign release outside lock triggered vm deinit with zero self-deadlock")

  /* Sink closure capturing owner whose deinit cancels the sink's AnyCancellable. */
  var sinkVmDeinit = 0
  let sinkPub = PassthroughSubject<Int, Never>()
  do {
    let vm = SelfOwnedVM { sinkVmDeinit += 1 }
    sinkPub.sink(
      receiveCompletion: { _ in _ = vm.prop },
      receiveValue: { vm.prop = $0 }
    ).store(in: &vm.bag)
    sinkPub.send(7)
  }
  sinkPub.send(completion: .finished)
  check(sinkVmDeinit == 1, "Sink closure drop outside lock triggered vm deinit cleanly")

  /* Autoconnect delivers without external ref to Autoconnect object + sync-cancel/reconnect. */
  let acSubj = PassthroughSubject<Int, Never>()
  var acVals: [Int] = []
  let acCanc = acSubj.makeConnectable().autoconnect().sink { acVals.append($0) }
  acSubj.send(10)
  acSubj.send(20)
  check(acVals == [10, 20], "makeConnectable().autoconnect().sink delivers with no external Autoconnect ref")
  acCanc.cancel()

  var acConnects = 0
  var acCancels = 0
  let acRe = acSubj.handleEvents(
    receiveSubscription: { _ in acConnects += 1 },
    receiveCancel: { acCancels += 1 }
  ).makeConnectable().autoconnect()
  var firstCanc: AnyCancellable?
  var syncVals: [Int] = []
  firstCanc = acRe.sink { v in
    syncVals.append(v)
    firstCanc?.cancel()
  }
  acSubj.send(1)
  acSubj.send(2)
  check(syncVals == [1] && acConnects == 1 && acCancels == 1,
        "Autoconnect sync cancel drops connection cleanly")
  var reconnVals: [Int] = []
  let secondCanc = acRe.sink { reconnVals.append($0) }
  acSubj.send(3)
  check(reconnVals == [3] && acConnects == 2,
        "Autoconnect reconnects cleanly after prior cancellation")
  secondCanc.cancel()

  /* AsyncPublisher iterator deinit cancels upstream immediately (zero retain cycle) + bounded stream. */
  var asyncCancelled = false
  let apSubj = PassthroughSubject<Int, Never>()
  do {
    let pub = apSubj.handleEvents(receiveCancel: { asyncCancelled = true })
    let iter = pub.values.makeAsyncIterator()
    _ = iter
  }
  check(asyncCancelled, "AsyncPublisher iterator deinit cancels upstream subscription (zero retain cycle)")

  let sem500 = DispatchSemaphore(value: 0)
  var got500 = 0
  var sum500 = 0
  Task {
    for await v in (0..<500).publisher.values {
      got500 += 1
      sum500 += v
    }
    sem500.signal()
  }
  let wait500 = sem500.wait(timeout: .now() + .seconds(5))
  check(wait500 == .success && got500 == 500 && sum500 == 499 * 500 / 2,
        "AsyncPublisher bounded demand-driven stream delivers 500 elements intact")

  /* Future async fulfill without external Future ref + zero-demand buffering. */
  let futSem = DispatchSemaphore(value: 0)
  var futVal = 0
  var futFin = false
  var futBag = Set<AnyCancellable>()
  Future<Int, Never> { promise in
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(15)) {
      promise(.success(321))
    }
  }.sink(
    receiveCompletion: { _ in
      futFin = true
      futSem.signal()
    },
    receiveValue: { futVal = $0 }
  ).store(in: &futBag)
  check(futSem.wait(timeout: .now() + .seconds(5)) == .success && futVal == 321 && futFin,
        "Async Future stays retained until promise fulfills")

  let syncFut = Future<Int, Never> { $0(.success(555)) }
  let manSub = ManualDemandSub<Int>()
  syncFut.subscribe(manSub)
  check(manSub.values.isEmpty && manSub.completions == 0,
        "Future buffers fulfilled value while demand == 0")
  manSub.subscription?.request(.max(1))
  check(manSub.values == [555] && manSub.completions == 1,
        "Future delivers buffered value and completion on demand > 0")

  /* assign(to: &$published) lifecycle, objectWillChange, re-assignment, and deinit cancel. */
  var p1Canc = 0
  var p2Canc = 0
  var wcHits = 0
  let pSrc1 = PassthroughSubject<Int, Never>()
  let pSrc2 = PassthroughSubject<Int, Never>()
  do {
    let m = TestModel()
    let wc = m.objectWillChange.sink { wcHits += 1 }
    pSrc1.handleEvents(receiveCancel: { p1Canc += 1 }).assign(to: &m.$count)
    pSrc1.send(101)
    check(m.count == 101 && wcHits == 1, "assign(to: &$published) updates value and fires objectWillChange")
    pSrc2.handleEvents(receiveCancel: { p2Canc += 1 }).assign(to: &m.$count)
    check(p1Canc == 1, "re-assigning to &$published cancels previous subscription")
    pSrc1.send(102)
    pSrc2.send(202)
    check(m.count == 202 && wcHits == 2, "new assign(to: &$published) drives property cleanly")
    wc.cancel()
  }
  check(p2Canc == 1, "assign(to: &$published) cancels subscription when owner model deinits")

  /* subscribe(on:) immediate cancel before scheduler runs. */
  let sched = VirtualScheduler()
  var subOnVals: [Int] = []
  let subOnSrc = PassthroughSubject<Int, Never>()
  let subOnC = subOnSrc.subscribe(on: sched).sink { subOnVals.append($0) }
  subOnC.cancel()
  sched.advance(by: .milliseconds(10))
  subOnSrc.send(99)
  check(subOnVals.isEmpty, "subscribe(on:) immediate cancel prevents late delivery")

  /* dropFirst multi-request, receive(on:) FIFO ordering, flatMap/switchToLatest async inner, combineLatest zero-demand. */
  let dropSub = ManualDemandSub<Int>()
  [1, 2, 3, 4, 5].publisher.dropFirst(2).subscribe(dropSub)
  dropSub.subscription?.request(.max(1))
  dropSub.subscription?.request(.max(1))
  check(dropSub.values == [3, 4], "dropFirst handles incremental max(1) demand without over-dropping")

  var roOrder: [String] = []
  let roPub = PassthroughSubject<Int, Never>()
  let roC = roPub.receive(on: sched).sink(
    receiveCompletion: { _ in roOrder.append("done") },
    receiveValue: { roOrder.append("v\($0)") }
  )
  roPub.send(1)
  roPub.send(2)
  roPub.send(completion: .finished)
  sched.advance(by: .milliseconds(10))
  check(roOrder == ["v1", "v2", "done"], "receive(on:) preserves FIFO ordering between values and completion")
  roC.cancel()

  let fmOuter = PassthroughSubject<PassthroughSubject<Int, Never>, Never>()
  let fmInner = PassthroughSubject<Int, Never>()
  var fmDone = false
  var fmVals: [Int] = []
  let fmC = fmOuter.flatMap { $0 }.sink(
    receiveCompletion: { _ in fmDone = true },
    receiveValue: { fmVals.append($0) }
  )
  fmOuter.send(fmInner)
  fmOuter.send(completion: .finished)
  check(!fmDone, "flatMap does not finish while active inner publisher is still open")
  fmInner.send(88)
  fmInner.send(completion: .finished)
  check(fmVals == [88] && fmDone, "flatMap finishes after active inner completes")
  fmC.cancel()

  let clA = PassthroughSubject<Int, Never>()
  let clB = PassthroughSubject<Int, Never>()
  let clSub = ManualDemandSub<(Int, Int)>()
  clA.combineLatest(clB).subscribe(clSub)
  clA.send(1)
  clB.send(2)
  check(clSub.values.isEmpty, "combineLatest buffers when downstream demand == 0")
  clSub.subscription?.request(.max(1))
  check(clSub.values.count == 1 && clSub.values[0].0 == 1 && clSub.values[0].1 == 2,
        "combineLatest flushes pending pair on demand > 0")
}

@main
struct CombineRealTestMain {
  static func main() {
    testABIFrozenLayout()
    testSubjectsAndCancel()
    testPublishedAndObservableObject()
    testOperators()
    testSchedulerOperators()
    testAsyncPublisher()
    testDemandLifecycleAndConcurrencyEdges()
    testConcurrentStress()
    print("Combine real host suite: \(gPassed) passed, \(gFailed) failed")
    if gFailed != 0 {
      exit(1)
    }
  }
}
