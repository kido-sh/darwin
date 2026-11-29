/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room host test compiled DIRECTLY against our actual
 * nix/kl/swift-overlays/OSOverlay.swift + os_overlay_helpers.c AND
 * nix/kl/swift-overlays/DispatchOverlay.swift + dispatch_overlay_helpers.c.
 */

/* --- 1. OSAllocatedUnfairLock ABI & ManagedBuffer concurrency test --- */
func runOSLockTests() {
  /* @frozen single-pointer ManagedBuffer layout MUST be 8 bytes on 64-bit Darwin. */
  precondition(MemoryLayout<OSAllocatedUnfairLock<Int>>.size == 8)
  precondition(MemoryLayout<OSAllocatedUnfairLock<Void>>.size == 8)

  let lock = OSAllocatedUnfairLock(initialState: 0)
  let sem = kido_dispatch_semaphore_create(0)
  let q = DispatchQueue(label: "org.example.kido-real-lock", attributes: .concurrent)
  for _ in 0..<4 {
    q.async {
      for _ in 0..<10000 {
        lock.withLock { $0 += 1 }
      }
      _ = sem.signal()
    }
  }
  for _ in 0..<4 {
    precondition(sem.wait(timeout: .now() + .seconds(10)) == .success)
  }
  let finalVal = lock.withLock { $0 }
  precondition(finalVal == 40000, "OSAllocatedUnfairLock lost updates: \(finalVal)")

  let maybe = lock.withLockIfAvailable { state -> Int in
    state += 5
    return state
  }
  precondition(maybe == 40005)

  let voidLock = OSAllocatedUnfairLock()
  voidLock.lock()
  precondition(!voidLock.lockIfAvailable())
  voidLock.unlock()
  precondition(voidLock.lockIfAvailable())
  voidLock.unlock()
  let r = voidLock.withLock { 123 }
  precondition(r == 123)
}

/* --- 2. DispatchTime / DispatchTimeInterval / Stride overflow & NaN safety --- */
func runDispatchSafetyTests() {
  /* Negative overflow MUST clamp to Int64.min, never Int64.max */
  precondition(DispatchTimeInterval.seconds(Int.min)._nanoseconds == Int64.min)
  precondition(DispatchTimeInterval.milliseconds(Int.min)._nanoseconds == Int64.min)
  precondition(DispatchTimeInterval.microseconds(Int.min)._nanoseconds == Int64.min)
  precondition(DispatchTimeInterval.seconds(Int.max)._nanoseconds == Int64.max)

  /* NaN / +Inf / -Inf / huge Double must never trap */
  let now = DispatchTime.now()
  precondition((now + Double.nan) == .distantFuture)
  precondition((now + Double.infinity) == .distantFuture)
  precondition((now + 1e30) == .distantFuture)
  _ = now + (-Double.infinity)
  _ = now + (-1e30)

  let sNaN = DispatchQueue.SchedulerTimeType.Stride(floatLiteral: .nan)
  precondition(sNaN == DispatchQueue.SchedulerTimeType.Stride(.nanoseconds(Int.max)))
  let sNegInf = DispatchQueue.SchedulerTimeType.Stride(floatLiteral: -.infinity)
  precondition(sNegInf == DispatchQueue.SchedulerTimeType.Stride(.nanoseconds(Int.min)))
  let sIntMin = DispatchQueue.SchedulerTimeType.Stride(integerLiteral: Int.min)
  precondition(sIntMin == DispatchQueue.SchedulerTimeType.Stride(.nanoseconds(Int.min)))

  /* @frozen DispatchTimeoutResult ABI layout == 1 byte. */
  precondition(MemoryLayout<DispatchTimeoutResult>.size == 1)

  /* DispatchQueue.SchedulerTimeType.Stride saturating arithmetic & Int.min magnitude. */
  let sMax = DispatchQueue.SchedulerTimeType.Stride.nanoseconds(Int.max)
  let sMin = DispatchQueue.SchedulerTimeType.Stride.nanoseconds(Int.min)
  precondition((sMax + .nanoseconds(1)) == sMax, "Stride + overflow must saturate")
  precondition((sMin - .nanoseconds(1)) == sMin, "Stride - underflow must saturate")
  precondition((sMax * .nanoseconds(2)) == sMax, "Stride * overflow must saturate")
  precondition((sMin * .nanoseconds(2)) == sMin, "Stride * negative overflow must saturate")
  precondition((sMin * .nanoseconds(-1)) == sMax, "Int.min * -1 must saturate to Int.max")
  precondition(sMin.magnitude == Int.max, "Int.min magnitude must not trap")

  /* Non-positive interval in DispatchQueue.schedule clamps safely (no 1ns spin). */
  let cZero = DispatchQueue.global().schedule(
    after: DispatchQueue.SchedulerTimeType(.now() + .seconds(60)),
    interval: .nanoseconds(0),
    tolerance: .nanoseconds(0),
    options: nil
  ) {}
  cZero.cancel()
}

@main
enum KidoDispatchOSRealMain {
  static func main() {
    runOSLockTests()
    runDispatchSafetyTests()
    print("t_dispatch_os_real (clean-room os+Dispatch): PASS")
  }
}
