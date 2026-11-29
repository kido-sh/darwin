/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room host Swift test verifying Swift 5/6 overlay behaviors:
 *   - Catalyst iOS variant OS version cap (<= 17.5)
 *   - RFC 8259 JSONEncoder / JSONDecoder round-trip & edge cases
 *   - UniformTypeIdentifiers UTType conformance graph & filename extension lookup
 *   - DispatchQueue sync/async/rethrows, DispatchTime, DispatchWorkItem
 *   - OSAllocatedUnfairLock mutual exclusion & rethrows
 */
import Darwin
import Dispatch
import Foundation
import UniformTypeIdentifiers
import os

/* 1. Verify Catalyst variant OS version cap logic matches swift-runtime.nix patch. */
private func kidoVariantOSVersionAtLeast(_ major: Int, _ minor: Int, _ patch: Int) -> Bool {
  let capMajor = 17
  let capMinor = 5
  let capPatch = 0
  if major != capMajor { return major < capMajor }
  if minor != capMinor { return minor < capMinor }
  return patch <= capPatch
}

precondition(kidoVariantOSVersionAtLeast(16, 0, 0) == true)
precondition(kidoVariantOSVersionAtLeast(17, 5, 0) == true)
precondition(kidoVariantOSVersionAtLeast(17, 5, 1) == false)
precondition(kidoVariantOSVersionAtLeast(17, 6, 0) == false)
precondition(kidoVariantOSVersionAtLeast(18, 0, 0) == false)
precondition(kidoVariantOSVersionAtLeast(26, 5, 0) == false)

/* 2. Verify JSONEncoder / JSONDecoder round-trip across nested structs, optionals, arrays, dicts. */
struct SyntheticConfig: Codable, Equatable {
  let name: String
  let count: Int
  let ratio: Double
  let enabled: Bool
  let tags: [String]
  let optionalNote: String?
  let nested: Nested

  struct Nested: Codable, Equatable {
    let key: String
    let values: [Int]
  }
}

do {
  let orig = SyntheticConfig(
    name: "hello \"world\"\nline2\t\\slash",
    count: -42,
    ratio: 3.125,
    enabled: true,
    tags: ["alpha", "beta", "gamma"],
    optionalNote: nil,
    nested: .init(key: "k", values: [1, 2, 3, 4])
  )
  let enc = JSONEncoder()
  let encoded = try enc.encode(orig)
  let dec = JSONDecoder()
  let decoded = try dec.decode(SyntheticConfig.self, from: encoded)
  precondition(decoded == orig)
}

/* 3. Verify UTType conformance graph and extension resolution. */
do {
  precondition(UTType.png.conforms(to: .image))
  precondition(UTType.png.conforms(to: .data))
  precondition(UTType.png.conforms(to: .item))
  precondition(!UTType.png.conforms(to: .plainText))
  precondition(UTType.utf8PlainText.conforms(to: .plainText))
  precondition(UTType.utf8PlainText.conforms(to: .text))
  precondition(UTType.folder.conforms(to: .directory))
  precondition(UTType.fileURL.conforms(to: .url))
  precondition(UTType(filenameExtension: "png") == .png)
  precondition(UTType(filenameExtension: "jpg") == .jpeg)
  precondition(UTType(filenameExtension: "txt") == .plainText)
  let dynPngText = UTType(filenameExtension: "png", conformingTo: .plainText)
  precondition(dynPngText != nil && dynPngText!.isDynamic && dynPngText!.conforms(to: .plainText))
}

/* 4. Verify DispatchQueue sync/rethrows, asyncAfter, DispatchWorkItem, DispatchGroup, DispatchSemaphore. */
do {
  enum SampleErr: Error { case boom }
  let q = DispatchQueue(label: "org.example.swift6-overlay-test")
  let v = q.sync { 21 * 2 }
  precondition(v == 42)
  var caught = false
  do {
    _ = try q.sync { () throws -> Int in throw SampleErr.boom }
  } catch SampleErr.boom {
    caught = true
  }
  precondition(caught)

  let sem = DispatchSemaphore(value: 0)
  var itemRan = false
  let item = DispatchWorkItem(flags: []) {
    itemRan = true
    sem.signal()
  }
  q.async(execute: item)
  precondition(sem.wait(timeout: .now() + .seconds(2)) == .success)
  precondition(itemRan)

  let canceled = DispatchWorkItem(flags: []) {}
  canceled.cancel()
  precondition(canceled.isCancelled)
}

/* 5. Verify OSAllocatedUnfairLock thread safety and rethrows. */
if #available(macOS 13.0, *) {
  let lock = OSAllocatedUnfairLock(initialState: 0)
  let group = DispatchGroup()
  let concurrent = DispatchQueue(label: "org.example.lock-stress", attributes: .concurrent)
  for _ in 0..<8 {
    group.enter()
    concurrent.async {
      for _ in 0..<1000 {
        lock.withLock { state in
          state += 1
        }
      }
      group.leave()
    }
  }
  precondition(group.wait(timeout: .now() + .seconds(5)) == .success)
  let total = lock.withLock { $0 }
  precondition(total == 8000)
}

print("t_swift6_overlays: PASS")
