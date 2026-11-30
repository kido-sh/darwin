/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room host test compiled DIRECTLY against our actual
 * nix/kl/swift-overlays/{FoundationData,FoundationJSON,FoundationOverlay}.swift
 * (zero Apple Swift Foundation overlay imported).
 */

/* --- 1. JSONEncoder / JSONDecoder nested container and RFC 8259 regressions --- */

struct NestedEncodingBox: Codable, Equatable {
  enum OuterKeys: String, CodingKey { case meta, items, extra, sub }
  enum MetaKeys: String, CodingKey { case tag, level }
  enum ItemKeys: String, CodingKey { case id, score }

  let tag: String
  let level: Int
  let items: [(String, Int)]
  let matrix: [[Int]]
  let extraVal: String
  let subVal: Int

  init(tag: String, level: Int, items: [(String, Int)], matrix: [[Int]], extraVal: String, subVal: Int) {
    self.tag = tag
    self.level = level
    self.items = items
    self.matrix = matrix
    self.extraVal = extraVal
    self.subVal = subVal
  }

  static func == (lhs: NestedEncodingBox, rhs: NestedEncodingBox) -> Bool {
    guard lhs.tag == rhs.tag && lhs.level == rhs.level &&
          lhs.matrix == rhs.matrix && lhs.extraVal == rhs.extraVal &&
          lhs.subVal == rhs.subVal && lhs.items.count == rhs.items.count else {
      return false
    }
    for i in 0..<lhs.items.count {
      if lhs.items[i].0 != rhs.items[i].0 || lhs.items[i].1 != rhs.items[i].1 {
        return false
      }
    }
    return true
  }

  func encode(to encoder: Encoder) throws {
    var root = encoder.container(keyedBy: OuterKeys.self)
    var meta = root.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)
    try meta.encode(tag, forKey: .tag)
    try meta.encode(level, forKey: .level)

    var unkeyedItems = root.nestedUnkeyedContainer(forKey: .items)
    for (id, score) in items {
      var elem = unkeyedItems.nestedContainer(keyedBy: ItemKeys.self)
      try elem.encode(id, forKey: .id)
      try elem.encode(score, forKey: .score)
    }

    var matContainer = root.nestedUnkeyedContainer(forKey: .extra)
    for row in matrix {
      var rowCont = matContainer.nestedUnkeyedContainer()
      for cell in row {
        try rowCont.encode(cell)
      }
    }

    let superKeyEnc = root.superEncoder(forKey: .sub)
    var single = superKeyEnc.singleValueContainer()
    try single.encode(subVal)

    let defSuper = root.superEncoder()
    var defSingle = defSuper.singleValueContainer()
    try defSingle.encode(extraVal)
  }

  init(from decoder: Decoder) throws {
    let root = try decoder.container(keyedBy: OuterKeys.self)
    let meta = try root.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)
    self.tag = try meta.decode(String.self, forKey: .tag)
    self.level = try meta.decode(Int.self, forKey: .level)

    var unkeyedItems = try root.nestedUnkeyedContainer(forKey: .items)
    var parsedItems: [(String, Int)] = []
    while !unkeyedItems.isAtEnd {
      let elem = try unkeyedItems.nestedContainer(keyedBy: ItemKeys.self)
      parsedItems.append((try elem.decode(String.self, forKey: .id), try elem.decode(Int.self, forKey: .score)))
    }
    self.items = parsedItems

    var matCont = try root.nestedUnkeyedContainer(forKey: .extra)
    var parsedMat: [[Int]] = []
    while !matCont.isAtEnd {
      var rowCont = try matCont.nestedUnkeyedContainer()
      var row: [Int] = []
      while !rowCont.isAtEnd {
        row.append(try rowCont.decode(Int.self))
      }
      parsedMat.append(row)
    }
    self.matrix = parsedMat

    let subDec = try root.superDecoder(forKey: .sub)
    self.subVal = try subDec.singleValueContainer().decode(Int.self)

    let defDec = try root.superDecoder()
    self.extraVal = try defDec.singleValueContainer().decode(String.self)
  }
}

struct DeepNode: Encodable {
  let depth: Int
  func encode(to encoder: Encoder) throws {
    var c = encoder.unkeyedContainer()
    if depth > 0 {
      try c.encode(DeepNode(depth: depth - 1))
    } else {
      try c.encode(1)
    }
  }
}

func runJSONTests() throws {
  let enc = JSONEncoder()
  enc.outputFormatting = [.sortedKeys]
  let dec = JSONDecoder()

  /* Nested keyed/unkeyed containers & superEncoder(forKey:) must NOT drop data */
  let orig = NestedEncodingBox(
    tag: "alpha",
    level: 7,
    items: [("a", 10), ("b", 20)],
    matrix: [[1, 2], [3, 4, 5]],
    extraVal: "super-payload",
    subVal: 99
  )
  let data = try enc.encode(orig)
  let decoded = try dec.decode(NestedEncodingBox.self, from: data)
  precondition(decoded == orig, "Nested JSON round-trip mismatch")

  /* Non-finite Double/Float MUST throw EncodingError.invalidValue by default */
  for bad in [Double.nan, Double.infinity, -Double.infinity] {
    var threw = false
    do {
      _ = try enc.encode([bad])
    } catch EncodingError.invalidValue {
      threw = true
    }
    precondition(threw, "Non-finite Double should throw EncodingError.invalidValue")
  }
  do {
    var threw = false
    do {
      _ = try enc.encode([Float.nan])
    } catch EncodingError.invalidValue {
      threw = true
    }
    precondition(threw, "Non-finite Float should throw EncodingError.invalidValue")
  }

  /* convertToString strategy works for non-finite floats */
  let strEnc = JSONEncoder()
  strEnc.nonConformingFloatEncodingStrategy = .convertToString(
    positiveInfinity: "+inf", negativeInfinity: "-inf", nan: "NaN"
  )
  let infData = try strEnc.encode([Double.infinity, -Double.infinity, Double.nan])
  let infStrings = try dec.decode([String].self, from: infData)
  precondition(infStrings == ["+inf", "-inf", "NaN"])

  /* Encode depth > 128 throws cleanly */
  do {
    var threw = false
    do {
      _ = try enc.encode(DeepNode(depth: 140))
    } catch {
      threw = true
    }
    precondition(threw, "Deep encode (>128) must throw")
  }

  /* RFC 8259 leading zeros rejected */
  for badNum in ["01", "0123", "-01", "00"] {
    var threw = false
    do {
      _ = try dec.decode(Int.self, from: Data(badNum.utf8))
    } catch {
      threw = true
    }
    precondition(threw, "Leading zero \(badNum) must be rejected")
  }
  let zeroVal = try dec.decode(Int.self, from: Data("0".utf8))
  precondition(zeroVal == 0)
  let negHalf = try dec.decode(Double.self, from: Data("-0.5".utf8))
  precondition(negHalf == -0.5)

  /* Overflowing Double (1e400) and Float (1e100) rejected */
  do {
    var threwD = false
    do {
      _ = try dec.decode(Double.self, from: Data("1e400".utf8))
    } catch {
      threwD = true
    }
    precondition(threwD, "1e400 Double must be rejected")

    var threwF = false
    do {
      _ = try dec.decode(Float.self, from: Data("1e100".utf8))
    } catch {
      threwF = true
    }
    precondition(threwF, "1e100 Float overflow must be rejected")
  }

  /* Invalid UTF-8 bytes in JSON string rejected */
  let badUTF8Cases: [[UInt8]] = [
    [0x22, 0xff, 0x22],
    [0x22, 0xc0, 0xaf, 0x22],
    [0x22, 0xed, 0xa0, 0x80, 0x22],
    [0x22, 0xf4, 0x90, 0x80, 0x80, 0x22],
  ]
  for raw in badUTF8Cases {
    var threw = false
    do {
      _ = try dec.decode(String.self, from: Data(raw))
    } catch {
      threw = true
    }
    precondition(threw, "Invalid UTF-8 JSON string must be rejected")
  }
}

/* --- 2. Data in-place append/subscript & COW --- */

func runDataTests() {
  var d = Data()
  for i in 0..<256 {
    d.append(Data([UInt8(i & 0xff)]))
  }
  precondition(d.count == 256)
  for i in 0..<256 {
    precondition(d[i] == UInt8(i & 0xff))
  }
  /* COW isolation on subscript setter and append */
  let snap = d
  d[10] = 0xaa
  d.append(Data([0xbb, 0xcc]))
  precondition(snap.count == 256 && snap[10] == 10)
  precondition(d.count == 258 && d[10] == 0xaa && d[256] == 0xbb && d[257] == 0xcc)
}

/* --- 3. URLRequest / URLComponents COW, String strict UTF-8/ASCII, Substring range(of:), CVarArg, FormatStyle --- */

func runFoundationOverlayTests() {
  /* URLRequest COW */
  let u = URL(string: "https://example.com/a")!
  var req1 = URLRequest(url: u)
  req1.setValue("v1", forHTTPHeaderField: "X-Test")
  var req2 = req1
  req2.setValue("v2", forHTTPHeaderField: "X-Test")
  precondition(req1.value(forHTTPHeaderField: "X-Test") == "v1", "URLRequest COW violated")
  precondition(req2.value(forHTTPHeaderField: "X-Test") == "v2")

  /* URLComponents COW */
  let c1 = URLComponents(string: "https://example.com/one")!
  var c2 = c1
  c2.path = "/two"
  c2.host = "other.example"
  precondition(c1.path == "/one" && c1.host == "example.com", "URLComponents COW violated")
  precondition(c2.path == "/two" && c2.host == "other.example")

  /* Strict UTF-8 & ASCII validation in String(data:encoding:) and removingPercentEncoding */
  precondition(String(data: Data([0x41, 0x42]), encoding: .ascii) == "AB")
  precondition(String(data: Data([0x41, 0x80]), encoding: .ascii) == nil)
  precondition(String(data: Data([0xff]), encoding: .utf8) == nil)
  precondition(String(data: Data([0xc0, 0xaf]), encoding: .utf8) == nil)
  precondition(String(data: Data([0xed, 0xa0, 0x80]), encoding: .utf8) == nil)
  precondition(String(data: Data("hello \u{1F600}".utf8), encoding: .utf8) == "hello \u{1F600}")
  precondition("hello%20world".removingPercentEncoding == "hello world")
  precondition("bad%FFbyte".removingPercentEncoding == nil)
  precondition("overlong%C0%AF".removingPercentEncoding == nil)

  /* Substring.range(of:) and Unicode case-folding ("İ" expansion) */
  let full = "prefix-Hello World-suffix"
  let subStart = full.index(full.startIndex, offsetBy: 7)
  let sub = full[subStart...]
  let r = sub.range(of: "World")
  precondition(r != nil && sub[r!] == "World")

  /* Turkish dotted capital I (\u{0130}) lowercases to 2 scalars (i + combining dot) */
  let turkish = "A\u{0130}B"
  let ciFound = turkish.range(of: "b", options: .caseInsensitive)
  precondition(ciFound != nil && turkish[ciFound!] == "B")
  let ciFoundBack = turkish.range(of: "a", options: [.caseInsensitive, .backwards])
  precondition(ciFoundBack != nil && turkish[ciFoundBack!] == "A")

  /* FormatStyle finite/overflow safety */
  precondition(FloatingPointFormatStyle<Double>().precision(.fractionLength(2)).format(.nan) == "nan")
  precondition(FloatingPointFormatStyle<Double>().precision(.fractionLength(2)).format(.infinity) == "inf")
  precondition(FloatingPointFormatStyle<Double>().precision(.fractionLength(2)).format(1e30).count > 0)
  precondition(FloatingPointFormatStyle<Double>.Percent().format(.nan) == "nan%")
  precondition(FloatingPointFormatStyle<Double>.Percent().format(1e30).hasSuffix("%"))

  /* String._cVarArgEncoding returns a live autoreleased NSString (no instant UAF!) */
  let encWords = "hello-vararg-lifetime"._cVarArgEncoding
  precondition(encWords.count == 1 && encWords[0] != 0)
  let ptr = UnsafeRawPointer(bitPattern: encWords[0])!
  let ns = Unmanaged<NSString>.fromOpaque(ptr).takeUnretainedValue()
  precondition(String._unconditionallyBridgeFromObjectiveC(ns) == "hello-vararg-lifetime")

  /* padding with valid padIndex */
  precondition("ab".padding(toLength: 6, withPad: "123", startingAt: 1) == "ab2312")

  /* NSRunLoop.schedule finite fire-date guard (NaN / Inf must never trap). */
  let rl = NSRunLoop.current()
  rl.schedule(after: NSRunLoop.SchedulerTimeType(Date(timeIntervalSinceReferenceDate: .nan)),
              tolerance: .seconds(0), options: nil) {}
  rl.schedule(after: NSRunLoop.SchedulerTimeType(Date(timeIntervalSinceReferenceDate: .infinity)),
              tolerance: .seconds(0), options: nil) {}
  let cRl = rl.schedule(after: NSRunLoop.SchedulerTimeType(Date(timeIntervalSinceReferenceDate: .nan)),
                        interval: .seconds(0), tolerance: .seconds(0), options: nil) {}
  cRl.cancel()
}

/* --- 4. NSKeyValueObservation thread-safe proxy, .prior/.new, re-entrant invalidate --- */

@objcMembers
final class KVOBox: NSObject {
  dynamic var value: Int = 0
}

func runKVOTests() {
  let obj = KVOBox()
  var events: [(Int?, Int?, Bool)] = []
  var obs: NSKeyValueObservation?
  obs = obj.observe(\.value, options: [.old, .new, .prior]) { _, change in
    events.append((change.oldValue, change.newValue, change.isPrior))
    /* Verify re-entrant invalidate inside callback does not deadlock */
    if change.newValue == 2 {
      obs?.invalidate()
    }
  }
  obj.value = 1
  obj.value = 2
  obj.value = 3 /* must NOT fire after invalidate */
  obs?.invalidate() /* idempotent second invalidate */
  obs = nil

  precondition(events.count == 4, "Expected 2 prior+post pairs, got \(events.count)")
  /* First change: prior must have newValue == nil */
  precondition(events[0].2 == true && events[0].1 == nil && events[0].0 == 0)
  precondition(events[1].2 == false && events[1].0 == 0 && events[1].1 == 1)
  /* Second change: prior has newValue == nil, post has newValue == 2 */
  precondition(events[2].2 == true && events[2].1 == nil && events[2].0 == 1)
  precondition(events[3].2 == false && events[3].0 == 1 && events[3].1 == 2)
}

@objcMembers
final class FakeCoder: NSCoder {
  var store: [String: AnyObject] = [:]
  override func decodeObject(of aClass: AnyClass, forKey key: NSString) -> Any? {
    guard let v = store[String._unconditionallyBridgeFromObjectiveC(key)] else { return nil }
    return v.isKind(of: aClass) ? v : nil
  }
}

final class CodableBox: NSObject, NSCoding {
  let tag: Int
  init(tag: Int) { self.tag = tag }
  required init?(coder: NSCoder) {
    self.tag = 0
  }
}

func runNSCoderOverlayTests() {
  let coder = FakeCoder()
  coder.store["root"] = CodableBox(tag: 42)
  coder.store["wrong"] = NSObject()
  let ok: CodableBox? = coder.decodeObject(of: CodableBox.self, forKey: "root")
  precondition(ok?.tag == 42, "NSCoder.decodeObject(of:forKey:) must return matching type")
  let bad: CodableBox? = coder.decodeObject(of: CodableBox.self, forKey: "wrong")
  precondition(bad == nil, "NSCoder.decodeObject(of:forKey:) must reject mismatched type")
  let miss: CodableBox? = coder.decodeObject(of: CodableBox.self, forKey: "missing")
  precondition(miss == nil, "NSCoder.decodeObject(of:forKey:) must return nil on missing key")
}

@main
enum KidoOverlaysRealMain {
  static func main() throws {
    try runJSONTests()
    runDataTests()
    runFoundationOverlayTests()
    runKVOTests()
    runNSCoderOverlayTests()
    print("t_overlays_real (clean-room Foundation): PASS")
  }
}
