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

@main
struct CombineRealTestMain {
  static func main() {
    testSubjectsAndCancel()
    testPublishedAndObservableObject()
    testOperators()
    testSchedulerOperators()
    testAsyncPublisher()
    testConcurrentStress()
    print("Combine real host suite: \(gPassed) passed, \(gFailed) failed")
    if gFailed != 0 {
      exit(1)
    }
  }
}
