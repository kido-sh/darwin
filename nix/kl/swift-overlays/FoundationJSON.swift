/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room pure-Swift RFC 8259 JSONEncoder and JSONDecoder for
 * libswiftFoundation.dylib (Codable structs, enums, arrays, dicts, Data, Date, URL).
 */

private enum _JSONValue {
  case null
  case bool(Bool)
  case int(Int64)
  case uint(UInt64)
  case double(Double)
  case string(String)
  case array([_JSONBox])
  case object([String: _JSONBox])
}

private final class _JSONBox {
  var value: _JSONValue
  init(_ value: _JSONValue) { self.value = value }
}

private struct _JSONCodingKey: CodingKey {
  var stringValue: String
  var intValue: Int?

  init?(stringValue: String) {
    self.stringValue = stringValue
    self.intValue = nil
  }

  init?(intValue: Int) {
    self.stringValue = "Index \(intValue)"
    self.intValue = intValue
  }

  static let `super` = _JSONCodingKey(stringValue: "super")!
}

/* --- Strict RFC 3629 UTF-8 Validator --- */

private func _decodeStrictUTF8(_ bytes: [UInt8]) -> String? {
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
      if b0 == 0xe0 && b1 < 0xa0 { return nil } /* overlong */
      if b0 == 0xed && b1 >= 0xa0 { return nil } /* UTF-16 surrogate U+D800..U+DFFF */
      i += 3
    } else if b0 >= 0xf0 && b0 <= 0xf4 {
      guard i + 3 < n else { return nil }
      let b1 = bytes[i + 1]
      let b2 = bytes[i + 2]
      let b3 = bytes[i + 3]
      guard (b1 & 0xc0) == 0x80 && (b2 & 0xc0) == 0x80 && (b3 & 0xc0) == 0x80 else { return nil }
      if b0 == 0xf0 && b1 < 0x90 { return nil } /* overlong */
      if b0 == 0xf4 && b1 > 0x8f { return nil } /* > U+10FFFF */
      i += 4
    } else {
      return nil
    }
  }
  return String(decoding: bytes, as: UTF8.self)
}

/* --- RFC 8259 JSON Serializer --- */

private let _jsonMaxDepth = 128

private func _serializeJSON(
  _ val: _JSONValue,
  sortedKeys: Bool,
  floatStrategy: JSONEncoder.NonConformingFloatEncodingStrategy,
  depth: Int,
  out: inout [UInt8]
) throws {
  guard depth <= _jsonMaxDepth else {
    throw EncodingError.invalidValue(
      depth,
      EncodingError.Context(codingPath: [], debugDescription: "JSON encoding nesting depth exceeded")
    )
  }
  switch val {
  case .null:
    out.append(contentsOf: [0x6e, 0x75, 0x6c, 0x6c]) /* null */
  case .bool(let b):
    if b {
      out.append(contentsOf: [0x74, 0x72, 0x75, 0x65]) /* true */
    } else {
      out.append(contentsOf: [0x66, 0x61, 0x6c, 0x73, 0x65]) /* false */
    }
  case .int(let n):
    out.append(contentsOf: String(n).utf8)
  case .uint(let u):
    out.append(contentsOf: String(u).utf8)
  case .double(let d):
    if d.isFinite {
      out.append(contentsOf: String(d).utf8)
    } else {
      switch floatStrategy {
      case .throw:
        throw EncodingError.invalidValue(
          d,
          EncodingError.Context(codingPath: [], debugDescription: "Unable to encode non-conforming float \(d)")
        )
      case .convertToString(let posInf, let negInf, let nan):
        if d.isNaN {
          _serializeJSONString(nan, out: &out)
        } else if d > 0 {
          _serializeJSONString(posInf, out: &out)
        } else {
          _serializeJSONString(negInf, out: &out)
        }
      }
    }
  case .string(let s):
    _serializeJSONString(s, out: &out)
  case .array(let arr):
    out.append(0x5b) /* [ */
    for (idx, elem) in arr.enumerated() {
      if idx > 0 { out.append(0x2c) /* , */ }
      try _serializeJSON(
        elem.value,
        sortedKeys: sortedKeys,
        floatStrategy: floatStrategy,
        depth: depth + 1,
        out: &out
      )
    }
    out.append(0x5d) /* ] */
  case .object(let dict):
    out.append(0x7b) /* { */
    let keys = sortedKeys ? dict.keys.sorted() : Array(dict.keys)
    for (idx, k) in keys.enumerated() {
      if idx > 0 { out.append(0x2c) }
      _serializeJSONString(k, out: &out)
      out.append(0x3a) /* : */
      try _serializeJSON(
        dict[k]?.value ?? .null,
        sortedKeys: sortedKeys,
        floatStrategy: floatStrategy,
        depth: depth + 1,
        out: &out
      )
    }
    out.append(0x7d) /* } */
  }
}

private func _hexByte(_ n: UInt8) -> UInt8 {
  return n < 10 ? (0x30 + n) : (0x61 + (n - 10))
}

private func _serializeJSONString(_ s: String, out: inout [UInt8]) {
  out.append(0x22) /* " */
  for b in s.utf8 {
    switch b {
    case 0x22: out.append(contentsOf: [0x5c, 0x22])
    case 0x5c: out.append(contentsOf: [0x5c, 0x5c])
    case 0x08: out.append(contentsOf: [0x5c, 0x62])
    case 0x0c: out.append(contentsOf: [0x5c, 0x66])
    case 0x0a: out.append(contentsOf: [0x5c, 0x6e])
    case 0x0d: out.append(contentsOf: [0x5c, 0x72])
    case 0x09: out.append(contentsOf: [0x5c, 0x74])
    default:
      if b < 0x20 {
        out.append(contentsOf: [0x5c, 0x75, 0x30, 0x30, _hexByte(b >> 4), _hexByte(b & 0x0f)])
      } else {
        out.append(b)
      }
    }
  }
  out.append(0x22) /* " */
}

/* --- RFC 8259 JSON Parser --- */

private struct _JSONParser {
  let bytes: [UInt8]
  var pos: Int = 0
  var depth: Int = 0
  static let maxDepth = _jsonMaxDepth

  mutating func skipWS() {
    while pos < bytes.count {
      let b = bytes[pos]
      if b == 0x20 || b == 0x09 || b == 0x0a || b == 0x0d {
        pos += 1
      } else {
        break
      }
    }
  }

  mutating func parseDocument() throws -> _JSONValue {
    skipWS()
    let val = try parseValue()
    skipWS()
    if pos != bytes.count {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Trailing data in JSON"))
    }
    return val
  }

  mutating func parseValue() throws -> _JSONValue {
    skipWS()
    guard pos < bytes.count else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unexpected end of JSON"))
    }
    guard depth < _JSONParser.maxDepth else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "JSON nesting depth exceeded"))
    }
    switch bytes[pos] {
    case 0x7b: return try parseObject()
    case 0x5b: return try parseArray()
    case 0x22: return .string(try parseString())
    case 0x74:
      try expectLiteral([0x74, 0x72, 0x75, 0x65])
      return .bool(true)
    case 0x66:
      try expectLiteral([0x66, 0x61, 0x6c, 0x73, 0x65])
      return .bool(false)
    case 0x6e:
      try expectLiteral([0x6e, 0x75, 0x6c, 0x6c])
      return .null
    default:
      return try parseNumber()
    }
  }

  mutating func expectLiteral(_ lit: [UInt8]) throws {
    guard pos + lit.count <= bytes.count else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Truncated JSON literal"))
    }
    for i in 0..<lit.count {
      if bytes[pos + i] != lit[i] {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid JSON literal"))
      }
    }
    pos += lit.count
  }

  mutating func parseObject() throws -> _JSONValue {
    pos += 1 /* { */
    depth += 1
    defer { depth -= 1 }
    skipWS()
    var dict: [String: _JSONBox] = [:]
    if pos < bytes.count && bytes[pos] == 0x7d {
      pos += 1
      return .object(dict)
    }
    while true {
      skipWS()
      guard pos < bytes.count && bytes[pos] == 0x22 else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected JSON object key"))
      }
      let key = try parseString()
      skipWS()
      guard pos < bytes.count && bytes[pos] == 0x3a else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected ':' in JSON object"))
      }
      pos += 1
      let val = try parseValue()
      dict[key] = _JSONBox(val)
      skipWS()
      guard pos < bytes.count else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unterminated JSON object"))
      }
      if bytes[pos] == 0x7d {
        pos += 1
        return .object(dict)
      }
      guard bytes[pos] == 0x2c else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected ',' or '}' in JSON object"))
      }
      pos += 1
    }
  }

  mutating func parseArray() throws -> _JSONValue {
    pos += 1 /* [ */
    depth += 1
    defer { depth -= 1 }
    skipWS()
    var arr: [_JSONBox] = []
    if pos < bytes.count && bytes[pos] == 0x5d {
      pos += 1
      return .array(arr)
    }
    while true {
      arr.append(_JSONBox(try parseValue()))
      skipWS()
      guard pos < bytes.count else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unterminated JSON array"))
      }
      if bytes[pos] == 0x5d {
        pos += 1
        return .array(arr)
      }
      guard bytes[pos] == 0x2c else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected ',' or ']' in JSON array"))
      }
      pos += 1
    }
  }

  mutating func parseHex4() throws -> UInt16 {
    guard pos + 4 <= bytes.count else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Truncated unicode escape"))
    }
    var v: UInt16 = 0
    for _ in 0..<4 {
      let b = bytes[pos]
      pos += 1
      let nib: UInt16
      if b >= 0x30 && b <= 0x39 { nib = UInt16(b - 0x30) }
      else if b >= 0x61 && b <= 0x66 { nib = UInt16(b - 0x61 + 10) }
      else if b >= 0x41 && b <= 0x46 { nib = UInt16(b - 0x41 + 10) }
      else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid hex digit in unicode escape"))
      }
      v = (v << 4) | nib
    }
    return v
  }

  mutating func parseString() throws -> String {
    pos += 1 /* " */
    var out: [UInt8] = []
    while pos < bytes.count {
      let b = bytes[pos]
      pos += 1
      if b == 0x22 {
        guard let decoded = _decodeStrictUTF8(out) else {
          throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid UTF-8 in JSON string"))
        }
        return decoded
      }
      if b < 0x20 {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unescaped control char in JSON string"))
      }
      if b != 0x5c {
        out.append(b)
        continue
      }
      guard pos < bytes.count else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unterminated JSON escape"))
      }
      let esc = bytes[pos]
      pos += 1
      switch esc {
      case 0x22: out.append(0x22)
      case 0x5c: out.append(0x5c)
      case 0x2f: out.append(0x2f)
      case 0x62: out.append(0x08)
      case 0x66: out.append(0x0c)
      case 0x6e: out.append(0x0a)
      case 0x72: out.append(0x0d)
      case 0x74: out.append(0x09)
      case 0x75:
        let u1 = try parseHex4()
        let scalarVal: UInt32
        if u1 >= 0xd800 && u1 <= 0xdbff {
          guard pos + 2 <= bytes.count && bytes[pos] == 0x5c && bytes[pos + 1] == 0x75 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unpaired high surrogate"))
          }
          pos += 2
          let u2 = try parseHex4()
          guard u2 >= 0xdc00 && u2 <= 0xdfff else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid low surrogate"))
          }
          scalarVal = 0x10000 + ((UInt32(u1 - 0xd800) << 10) | UInt32(u2 - 0xdc00))
        } else {
          scalarVal = UInt32(u1)
        }
        guard let sc = Unicode.Scalar(scalarVal) else {
          throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid unicode scalar"))
        }
        out.append(contentsOf: String(sc).utf8)
      default:
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unknown JSON escape"))
      }
    }
    throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unterminated JSON string"))
  }

  mutating func parseNumber() throws -> _JSONValue {
    let start = pos
    if pos < bytes.count && bytes[pos] == 0x2d { pos += 1 }
    guard pos < bytes.count else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid JSON number"))
    }
    var isFloat = false
    if bytes[pos] == 0x30 {
      pos += 1
      /* RFC 8259 section 6: leading zeros are forbidden. */
      if pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Leading zero in JSON number"))
      }
    } else if bytes[pos] >= 0x31 && bytes[pos] <= 0x39 {
      while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
        pos += 1
      }
    } else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid JSON number"))
    }
    if pos < bytes.count && bytes[pos] == 0x2e {
      isFloat = true
      pos += 1
      var fracDigits = false
      while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
        fracDigits = true
        pos += 1
      }
      if !fracDigits {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid JSON fraction"))
      }
    }
    if pos < bytes.count && (bytes[pos] == 0x65 || bytes[pos] == 0x45) {
      isFloat = true
      pos += 1
      if pos < bytes.count && (bytes[pos] == 0x2b || bytes[pos] == 0x2d) { pos += 1 }
      var expDigits = false
      while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
        expDigits = true
        pos += 1
      }
      if !expDigits {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid JSON exponent"))
      }
    }
    let s = String(decoding: bytes[start..<pos], as: UTF8.self)
    if !isFloat {
      if let i = Int64(s) { return .int(i) }
      if let u = UInt64(s) { return .uint(u) }
    }
    guard let d = Double(s), d.isFinite else {
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unparseable or out-of-range JSON number"))
    }
    return .double(d)
  }
}

/* --- Encoder Implementation --- */

private final class _JSONEncoderImpl: Encoder {
  var codingPath: [CodingKey]
  var userInfo: [CodingUserInfoKey: Any]
  var root: _JSONBox
  let floatStrategy: JSONEncoder.NonConformingFloatEncodingStrategy

  init(
    codingPath: [CodingKey] = [],
    userInfo: [CodingUserInfoKey: Any] = [:],
    root: _JSONBox = _JSONBox(.null),
    floatStrategy: JSONEncoder.NonConformingFloatEncodingStrategy = .throw
  ) {
    self.codingPath = codingPath
    self.userInfo = userInfo
    self.root = root
    self.floatStrategy = floatStrategy
  }

  func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
    if case .object = root.value {} else {
      root.value = .object([:])
    }
    return KeyedEncodingContainer(_JSONKeyedEncodingContainer<Key>(encoder: self, box: root, codingPath: codingPath))
  }

  func unkeyedContainer() -> UnkeyedEncodingContainer {
    if case .array = root.value {} else {
      root.value = .array([])
    }
    return _JSONUnkeyedEncodingContainer(encoder: self, box: root, codingPath: codingPath)
  }

  func singleValueContainer() -> SingleValueEncodingContainer {
    return _JSONSingleValueEncodingContainer(encoder: self, box: root, codingPath: codingPath)
  }

  func validateFloat(_ value: Double, path: [CodingKey]) throws {
    if !value.isFinite {
      if case .throw = floatStrategy {
        throw EncodingError.invalidValue(
          value,
          EncodingError.Context(codingPath: path, debugDescription: "Unable to encode non-conforming float \(value)")
        )
      }
    }
  }

  func boxValue<T: Encodable>(_ value: T, path: [CodingKey]) throws -> _JSONBox {
    if let d = value as? Date {
      let t = d.timeIntervalSinceReferenceDate
      try validateFloat(t, path: path)
      return _JSONBox(.double(t))
    }
    if let data = value as? Data {
      return _JSONBox(.string(data.base64EncodedString()))
    }
    if let url = value as? URL {
      return _JSONBox(.string(url.absoluteString))
    }
    let child = _JSONBox(.null)
    let sub = _JSONEncoderImpl(codingPath: path, userInfo: userInfo, root: child, floatStrategy: floatStrategy)
    try value.encode(to: sub)
    return child
  }
}

private struct _JSONKeyedEncodingContainer<K: CodingKey>: KeyedEncodingContainerProtocol {
  typealias Key = K
  let encoder: _JSONEncoderImpl
  let box: _JSONBox
  let codingPath: [CodingKey]

  private func setBox(_ keyName: String, _ child: _JSONBox) {
    if case .object(var dict) = box.value {
      box.value = .null
      dict[keyName] = child
      box.value = .object(dict)
    } else {
      box.value = .object([keyName: child])
    }
  }

  private func set(_ key: K, _ val: _JSONValue) {
    setBox(key.stringValue, _JSONBox(val))
  }

  mutating func encodeNil(forKey key: K) throws { set(key, .null) }
  mutating func encode(_ value: Bool, forKey key: K) throws { set(key, .bool(value)) }
  mutating func encode(_ value: String, forKey key: K) throws { set(key, .string(value)) }
  mutating func encode(_ value: Double, forKey key: K) throws {
    try encoder.validateFloat(value, path: codingPath + [key])
    set(key, .double(value))
  }
  mutating func encode(_ value: Float, forKey key: K) throws {
    let d = Double(value)
    try encoder.validateFloat(d, path: codingPath + [key])
    set(key, .double(d))
  }
  mutating func encode(_ value: Int, forKey key: K) throws { set(key, .int(Int64(value))) }
  mutating func encode(_ value: Int8, forKey key: K) throws { set(key, .int(Int64(value))) }
  mutating func encode(_ value: Int16, forKey key: K) throws { set(key, .int(Int64(value))) }
  mutating func encode(_ value: Int32, forKey key: K) throws { set(key, .int(Int64(value))) }
  mutating func encode(_ value: Int64, forKey key: K) throws { set(key, .int(value)) }
  mutating func encode(_ value: UInt, forKey key: K) throws { set(key, .uint(UInt64(value))) }
  mutating func encode(_ value: UInt8, forKey key: K) throws { set(key, .uint(UInt64(value))) }
  mutating func encode(_ value: UInt16, forKey key: K) throws { set(key, .uint(UInt64(value))) }
  mutating func encode(_ value: UInt32, forKey key: K) throws { set(key, .uint(UInt64(value))) }
  mutating func encode(_ value: UInt64, forKey key: K) throws { set(key, .uint(value)) }
  mutating func encode<T: Encodable>(_ value: T, forKey key: K) throws {
    setBox(key.stringValue, try encoder.boxValue(value, path: codingPath + [key]))
  }

  mutating func nestedContainer<NestedKey: CodingKey>(
    keyedBy keyType: NestedKey.Type,
    forKey key: K
  ) -> KeyedEncodingContainer<NestedKey> {
    let child = _JSONBox(.object([:]))
    setBox(key.stringValue, child)
    return KeyedEncodingContainer(
      _JSONKeyedEncodingContainer<NestedKey>(encoder: encoder, box: child, codingPath: codingPath + [key])
    )
  }

  mutating func nestedUnkeyedContainer(forKey key: K) -> UnkeyedEncodingContainer {
    let child = _JSONBox(.array([]))
    setBox(key.stringValue, child)
    return _JSONUnkeyedEncodingContainer(encoder: encoder, box: child, codingPath: codingPath + [key])
  }

  mutating func superEncoder() -> Encoder {
    let child = _JSONBox(.null)
    setBox("super", child)
    return _JSONEncoderImpl(
      codingPath: codingPath + [_JSONCodingKey.super],
      userInfo: encoder.userInfo,
      root: child,
      floatStrategy: encoder.floatStrategy
    )
  }

  mutating func superEncoder(forKey key: K) -> Encoder {
    let child = _JSONBox(.null)
    setBox(key.stringValue, child)
    return _JSONEncoderImpl(
      codingPath: codingPath + [key],
      userInfo: encoder.userInfo,
      root: child,
      floatStrategy: encoder.floatStrategy
    )
  }
}

private struct _JSONUnkeyedEncodingContainer: UnkeyedEncodingContainer {
  let encoder: _JSONEncoderImpl
  let box: _JSONBox
  let codingPath: [CodingKey]

  var count: Int {
    if case .array(let a) = box.value { return a.count }
    return 0
  }

  private func appendBox(_ child: _JSONBox) {
    if case .array(var a) = box.value {
      box.value = .null
      a.append(child)
      box.value = .array(a)
    } else {
      box.value = .array([child])
    }
  }

  private func append(_ v: _JSONValue) {
    appendBox(_JSONBox(v))
  }

  mutating func encodeNil() throws { append(.null) }
  mutating func encode(_ value: Bool) throws { append(.bool(value)) }
  mutating func encode(_ value: String) throws { append(.string(value)) }
  mutating func encode(_ value: Double) throws {
    try encoder.validateFloat(value, path: codingPath)
    append(.double(value))
  }
  mutating func encode(_ value: Float) throws {
    let d = Double(value)
    try encoder.validateFloat(d, path: codingPath)
    append(.double(d))
  }
  mutating func encode(_ value: Int) throws { append(.int(Int64(value))) }
  mutating func encode(_ value: Int8) throws { append(.int(Int64(value))) }
  mutating func encode(_ value: Int16) throws { append(.int(Int64(value))) }
  mutating func encode(_ value: Int32) throws { append(.int(Int64(value))) }
  mutating func encode(_ value: Int64) throws { append(.int(value)) }
  mutating func encode(_ value: UInt) throws { append(.uint(UInt64(value))) }
  mutating func encode(_ value: UInt8) throws { append(.uint(UInt64(value))) }
  mutating func encode(_ value: UInt16) throws { append(.uint(UInt64(value))) }
  mutating func encode(_ value: UInt32) throws { append(.uint(UInt64(value))) }
  mutating func encode(_ value: UInt64) throws { append(.uint(value)) }
  mutating func encode<T: Encodable>(_ value: T) throws {
    let idxKey = _JSONCodingKey(intValue: count)!
    appendBox(try encoder.boxValue(value, path: codingPath + [idxKey]))
  }

  mutating func nestedContainer<NK: CodingKey>(keyedBy t: NK.Type) -> KeyedEncodingContainer<NK> {
    let idxKey = _JSONCodingKey(intValue: count)!
    let child = _JSONBox(.object([:]))
    appendBox(child)
    return KeyedEncodingContainer(
      _JSONKeyedEncodingContainer<NK>(encoder: encoder, box: child, codingPath: codingPath + [idxKey])
    )
  }

  mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
    let idxKey = _JSONCodingKey(intValue: count)!
    let child = _JSONBox(.array([]))
    appendBox(child)
    return _JSONUnkeyedEncodingContainer(encoder: encoder, box: child, codingPath: codingPath + [idxKey])
  }

  mutating func superEncoder() -> Encoder {
    let idxKey = _JSONCodingKey(intValue: count)!
    let child = _JSONBox(.null)
    appendBox(child)
    return _JSONEncoderImpl(
      codingPath: codingPath + [idxKey],
      userInfo: encoder.userInfo,
      root: child,
      floatStrategy: encoder.floatStrategy
    )
  }
}

private struct _JSONSingleValueEncodingContainer: SingleValueEncodingContainer {
  let encoder: _JSONEncoderImpl
  let box: _JSONBox
  let codingPath: [CodingKey]

  mutating func encodeNil() throws { box.value = .null }
  mutating func encode(_ value: Bool) throws { box.value = .bool(value) }
  mutating func encode(_ value: String) throws { box.value = .string(value) }
  mutating func encode(_ value: Double) throws {
    try encoder.validateFloat(value, path: codingPath)
    box.value = .double(value)
  }
  mutating func encode(_ value: Float) throws {
    let d = Double(value)
    try encoder.validateFloat(d, path: codingPath)
    box.value = .double(d)
  }
  mutating func encode(_ value: Int) throws { box.value = .int(Int64(value)) }
  mutating func encode(_ value: Int8) throws { box.value = .int(Int64(value)) }
  mutating func encode(_ value: Int16) throws { box.value = .int(Int64(value)) }
  mutating func encode(_ value: Int32) throws { box.value = .int(Int64(value)) }
  mutating func encode(_ value: Int64) throws { box.value = .int(value) }
  mutating func encode(_ value: UInt) throws { box.value = .uint(UInt64(value)) }
  mutating func encode(_ value: UInt8) throws { box.value = .uint(UInt64(value)) }
  mutating func encode(_ value: UInt16) throws { box.value = .uint(UInt64(value)) }
  mutating func encode(_ value: UInt32) throws { box.value = .uint(UInt64(value)) }
  mutating func encode(_ value: UInt64) throws { box.value = .uint(value) }
  mutating func encode<T: Encodable>(_ value: T) throws {
    box.value = try encoder.boxValue(value, path: codingPath).value
  }
}

/* --- Decoder Implementation --- */

private final class _JSONDecoderImpl: Decoder {
  var codingPath: [CodingKey]
  var userInfo: [CodingUserInfoKey: Any]
  let value: _JSONValue

  init(value: _JSONValue, codingPath: [CodingKey] = [], userInfo: [CodingUserInfoKey: Any] = [:]) {
    self.value = value
    self.codingPath = codingPath
    self.userInfo = userInfo
  }

  func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
    guard case .object(let dict) = value else {
      throw DecodingError.typeMismatch([String: Any].self, .init(codingPath: codingPath, debugDescription: "Expected JSON object"))
    }
    return KeyedDecodingContainer(_JSONKeyedDecodingContainer<Key>(decoder: self, dict: dict))
  }

  func unkeyedContainer() throws -> UnkeyedDecodingContainer {
    guard case .array(let arr) = value else {
      throw DecodingError.typeMismatch([Any].self, .init(codingPath: codingPath, debugDescription: "Expected JSON array"))
    }
    return _JSONUnkeyedDecodingContainer(decoder: self, array: arr)
  }

  func singleValueContainer() throws -> SingleValueDecodingContainer {
    return _JSONSingleValueDecodingContainer(decoder: self, value: value)
  }

  func unbox<T: Decodable>(_ val: _JSONValue, as type: T.Type, path: [CodingKey]) throws -> T {
    if type == Date.self {
      let d = try unboxDouble(val, path: path)
      return Date(timeIntervalSinceReferenceDate: d) as! T
    }
    if type == Data.self {
      if case .string(let b64) = val, let decoded = Data(base64Encoded: b64) {
        return decoded as! T
      }
      if case .array(let arr) = val {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(arr.count)
        for elem in arr {
          bytes.append(try unboxInteger(elem.value, as: UInt8.self, path: path))
        }
        return Data(bytes) as! T
      }
      throw DecodingError.typeMismatch(Data.self, .init(codingPath: path, debugDescription: "Expected base64 string or byte array"))
    }
    if type == URL.self {
      guard case .string(let s) = val, let u = URL(string: s) else {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Invalid URL string"))
      }
      return u as! T
    }
    let sub = _JSONDecoderImpl(value: val, codingPath: path, userInfo: userInfo)
    return try T(from: sub)
  }

  func unboxBool(_ val: _JSONValue, path: [CodingKey]) throws -> Bool {
    guard case .bool(let b) = val else {
      throw DecodingError.typeMismatch(Bool.self, .init(codingPath: path, debugDescription: "Expected Bool"))
    }
    return b
  }

  func unboxString(_ val: _JSONValue, path: [CodingKey]) throws -> String {
    guard case .string(let s) = val else {
      throw DecodingError.typeMismatch(String.self, .init(codingPath: path, debugDescription: "Expected String"))
    }
    return s
  }

  func unboxDouble(_ val: _JSONValue, path: [CodingKey]) throws -> Double {
    switch val {
    case .double(let d):
      guard d.isFinite else {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Non-finite Double"))
      }
      return d
    case .int(let i): return Double(i)
    case .uint(let u): return Double(u)
    default:
      throw DecodingError.typeMismatch(Double.self, .init(codingPath: path, debugDescription: "Expected Double"))
    }
  }

  func unboxFloat(_ val: _JSONValue, path: [CodingKey]) throws -> Float {
    let d = try unboxDouble(val, path: path)
    let f = Float(d)
    guard f.isFinite else {
      throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Float overflow"))
    }
    return f
  }

  func unboxInteger<I: FixedWidthInteger>(_ val: _JSONValue, as type: I.Type, path: [CodingKey]) throws -> I {
    switch val {
    case .int(let i):
      guard let conv = I(exactly: i) else {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Integer overflow"))
      }
      return conv
    case .uint(let u):
      guard let conv = I(exactly: u) else {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Unsigned integer overflow"))
      }
      return conv
    case .double(let d):
      guard let conv = I(exactly: d) else {
        throw DecodingError.typeMismatch(type, .init(codingPath: path, debugDescription: "Expected integer"))
      }
      return conv
    default:
      throw DecodingError.typeMismatch(type, .init(codingPath: path, debugDescription: "Expected integer"))
    }
  }
}

private struct _JSONKeyedDecodingContainer<K: CodingKey>: KeyedDecodingContainerProtocol {
  typealias Key = K
  let decoder: _JSONDecoderImpl
  let dict: [String: _JSONBox]
  var codingPath: [CodingKey] { return decoder.codingPath }
  var allKeys: [K] { return dict.keys.compactMap { K(stringValue: $0) } }

  func contains(_ key: K) -> Bool { return dict[key.stringValue] != nil }

  private func get(_ key: K) throws -> _JSONValue {
    guard let v = dict[key.stringValue] else {
      throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing key \(key.stringValue)"))
    }
    return v.value
  }

  func decodeNil(forKey key: K) throws -> Bool {
    guard let v = dict[key.stringValue] else { return true }
    if case .null = v.value { return true }
    return false
  }

  func decode(_ type: Bool.Type, forKey key: K) throws -> Bool { try decoder.unboxBool(try get(key), path: codingPath + [key]) }
  func decode(_ type: String.Type, forKey key: K) throws -> String { try decoder.unboxString(try get(key), path: codingPath + [key]) }
  func decode(_ type: Double.Type, forKey key: K) throws -> Double { try decoder.unboxDouble(try get(key), path: codingPath + [key]) }
  func decode(_ type: Float.Type, forKey key: K) throws -> Float { try decoder.unboxFloat(try get(key), path: codingPath + [key]) }
  func decode(_ type: Int.Type, forKey key: K) throws -> Int { try decoder.unboxInteger(try get(key), as: Int.self, path: codingPath + [key]) }
  func decode(_ type: Int8.Type, forKey key: K) throws -> Int8 { try decoder.unboxInteger(try get(key), as: Int8.self, path: codingPath + [key]) }
  func decode(_ type: Int16.Type, forKey key: K) throws -> Int16 { try decoder.unboxInteger(try get(key), as: Int16.self, path: codingPath + [key]) }
  func decode(_ type: Int32.Type, forKey key: K) throws -> Int32 { try decoder.unboxInteger(try get(key), as: Int32.self, path: codingPath + [key]) }
  func decode(_ type: Int64.Type, forKey key: K) throws -> Int64 { try decoder.unboxInteger(try get(key), as: Int64.self, path: codingPath + [key]) }
  func decode(_ type: UInt.Type, forKey key: K) throws -> UInt { try decoder.unboxInteger(try get(key), as: UInt.self, path: codingPath + [key]) }
  func decode(_ type: UInt8.Type, forKey key: K) throws -> UInt8 { try decoder.unboxInteger(try get(key), as: UInt8.self, path: codingPath + [key]) }
  func decode(_ type: UInt16.Type, forKey key: K) throws -> UInt16 { try decoder.unboxInteger(try get(key), as: UInt16.self, path: codingPath + [key]) }
  func decode(_ type: UInt32.Type, forKey key: K) throws -> UInt32 { try decoder.unboxInteger(try get(key), as: UInt32.self, path: codingPath + [key]) }
  func decode(_ type: UInt64.Type, forKey key: K) throws -> UInt64 { try decoder.unboxInteger(try get(key), as: UInt64.self, path: codingPath + [key]) }
  func decode<T: Decodable>(_ type: T.Type, forKey key: K) throws -> T {
    return try decoder.unbox(try get(key), as: type, path: codingPath + [key])
  }

  func nestedContainer<NK: CodingKey>(keyedBy type: NK.Type, forKey key: K) throws -> KeyedDecodingContainer<NK> {
    let sub = _JSONDecoderImpl(value: try get(key), codingPath: codingPath + [key], userInfo: decoder.userInfo)
    return try sub.container(keyedBy: type)
  }

  func nestedUnkeyedContainer(forKey key: K) throws -> UnkeyedDecodingContainer {
    let sub = _JSONDecoderImpl(value: try get(key), codingPath: codingPath + [key], userInfo: decoder.userInfo)
    return try sub.unkeyedContainer()
  }

  func superDecoder() throws -> Decoder {
    let val = dict["super"]?.value ?? .null
    return _JSONDecoderImpl(value: val, codingPath: codingPath + [_JSONCodingKey.super], userInfo: decoder.userInfo)
  }

  func superDecoder(forKey key: K) throws -> Decoder {
    return _JSONDecoderImpl(value: (try? get(key)) ?? .null, codingPath: codingPath + [key], userInfo: decoder.userInfo)
  }
}

private struct _JSONUnkeyedDecodingContainer: UnkeyedDecodingContainer {
  let decoder: _JSONDecoderImpl
  let array: [_JSONBox]
  var currentIndex: Int = 0
  var codingPath: [CodingKey] { return decoder.codingPath }
  var count: Int? { return array.count }
  var isAtEnd: Bool { return currentIndex >= array.count }

  private mutating func nextVal() throws -> _JSONValue {
    guard currentIndex < array.count else {
      throw DecodingError.valueNotFound(Any.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container at end"))
    }
    let v = array[currentIndex].value
    currentIndex += 1
    return v
  }

  mutating func decodeNil() throws -> Bool {
    guard currentIndex < array.count else { return false }
    if case .null = array[currentIndex].value {
      currentIndex += 1
      return true
    }
    return false
  }

  mutating func decode(_ type: Bool.Type) throws -> Bool { try decoder.unboxBool(try nextVal(), path: codingPath) }
  mutating func decode(_ type: String.Type) throws -> String { try decoder.unboxString(try nextVal(), path: codingPath) }
  mutating func decode(_ type: Double.Type) throws -> Double { try decoder.unboxDouble(try nextVal(), path: codingPath) }
  mutating func decode(_ type: Float.Type) throws -> Float { try decoder.unboxFloat(try nextVal(), path: codingPath) }
  mutating func decode(_ type: Int.Type) throws -> Int { try decoder.unboxInteger(try nextVal(), as: Int.self, path: codingPath) }
  mutating func decode(_ type: Int8.Type) throws -> Int8 { try decoder.unboxInteger(try nextVal(), as: Int8.self, path: codingPath) }
  mutating func decode(_ type: Int16.Type) throws -> Int16 { try decoder.unboxInteger(try nextVal(), as: Int16.self, path: codingPath) }
  mutating func decode(_ type: Int32.Type) throws -> Int32 { try decoder.unboxInteger(try nextVal(), as: Int32.self, path: codingPath) }
  mutating func decode(_ type: Int64.Type) throws -> Int64 { try decoder.unboxInteger(try nextVal(), as: Int64.self, path: codingPath) }
  mutating func decode(_ type: UInt.Type) throws -> UInt { try decoder.unboxInteger(try nextVal(), as: UInt.self, path: codingPath) }
  mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try decoder.unboxInteger(try nextVal(), as: UInt8.self, path: codingPath) }
  mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try decoder.unboxInteger(try nextVal(), as: UInt16.self, path: codingPath) }
  mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try decoder.unboxInteger(try nextVal(), as: UInt32.self, path: codingPath) }
  mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try decoder.unboxInteger(try nextVal(), as: UInt64.self, path: codingPath) }
  mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
    return try decoder.unbox(try nextVal(), as: type, path: codingPath)
  }

  mutating func nestedContainer<NK: CodingKey>(keyedBy type: NK.Type) throws -> KeyedDecodingContainer<NK> {
    let sub = _JSONDecoderImpl(value: try nextVal(), codingPath: codingPath, userInfo: decoder.userInfo)
    return try sub.container(keyedBy: type)
  }

  mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
    let sub = _JSONDecoderImpl(value: try nextVal(), codingPath: codingPath, userInfo: decoder.userInfo)
    return try sub.unkeyedContainer()
  }

  mutating func superDecoder() throws -> Decoder {
    return _JSONDecoderImpl(value: try nextVal(), codingPath: codingPath, userInfo: decoder.userInfo)
  }
}

private struct _JSONSingleValueDecodingContainer: SingleValueDecodingContainer {
  let decoder: _JSONDecoderImpl
  let value: _JSONValue
  var codingPath: [CodingKey] { return decoder.codingPath }

  func decodeNil() -> Bool {
    if case .null = value { return true }
    return false
  }

  func decode(_ type: Bool.Type) throws -> Bool { try decoder.unboxBool(value, path: codingPath) }
  func decode(_ type: String.Type) throws -> String { try decoder.unboxString(value, path: codingPath) }
  func decode(_ type: Double.Type) throws -> Double { try decoder.unboxDouble(value, path: codingPath) }
  func decode(_ type: Float.Type) throws -> Float { try decoder.unboxFloat(value, path: codingPath) }
  func decode(_ type: Int.Type) throws -> Int { try decoder.unboxInteger(value, as: Int.self, path: codingPath) }
  func decode(_ type: Int8.Type) throws -> Int8 { try decoder.unboxInteger(value, as: Int8.self, path: codingPath) }
  func decode(_ type: Int16.Type) throws -> Int16 { try decoder.unboxInteger(value, as: Int16.self, path: codingPath) }
  func decode(_ type: Int32.Type) throws -> Int32 { try decoder.unboxInteger(value, as: Int32.self, path: codingPath) }
  func decode(_ type: Int64.Type) throws -> Int64 { try decoder.unboxInteger(value, as: Int64.self, path: codingPath) }
  func decode(_ type: UInt.Type) throws -> UInt { try decoder.unboxInteger(value, as: UInt.self, path: codingPath) }
  func decode(_ type: UInt8.Type) throws -> UInt8 { try decoder.unboxInteger(value, as: UInt8.self, path: codingPath) }
  func decode(_ type: UInt16.Type) throws -> UInt16 { try decoder.unboxInteger(value, as: UInt16.self, path: codingPath) }
  func decode(_ type: UInt32.Type) throws -> UInt32 { try decoder.unboxInteger(value, as: UInt32.self, path: codingPath) }
  func decode(_ type: UInt64.Type) throws -> UInt64 { try decoder.unboxInteger(value, as: UInt64.self, path: codingPath) }
  func decode<T: Decodable>(_ type: T.Type) throws -> T {
    return try decoder.unbox(value, as: type, path: codingPath)
  }
}

/* --- Public JSONEncoder / JSONDecoder --- */

open class JSONEncoder {
  public struct OutputFormatting: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let prettyPrinted = OutputFormatting(rawValue: 1 << 0)
    public static let sortedKeys = OutputFormatting(rawValue: 1 << 1)
    public static let withoutEscapingSlashes = OutputFormatting(rawValue: 1 << 3)
  }

  public enum NonConformingFloatEncodingStrategy {
    case `throw`
    case convertToString(positiveInfinity: String, negativeInfinity: String, nan: String)
  }

  open var outputFormatting: OutputFormatting = []
  open var nonConformingFloatEncodingStrategy: NonConformingFloatEncodingStrategy = .throw
  open var userInfo: [CodingUserInfoKey: Any] = [:]

  public init() {}

  open func encode<T: Encodable>(_ value: T) throws -> Data {
    let impl = _JSONEncoderImpl(userInfo: userInfo, floatStrategy: nonConformingFloatEncodingStrategy)
    let boxed = try impl.boxValue(value, path: [])
    var bytes: [UInt8] = []
    try _serializeJSON(
      boxed.value,
      sortedKeys: outputFormatting.contains(.sortedKeys),
      floatStrategy: nonConformingFloatEncodingStrategy,
      depth: 0,
      out: &bytes
    )
    return Data(bytes)
  }
}

open class JSONDecoder {
  open var userInfo: [CodingUserInfoKey: Any] = [:]

  public init() {}

  open func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    var parser = _JSONParser(bytes: Array(data))
    let root = try parser.parseDocument()
    let impl = _JSONDecoderImpl(value: root, userInfo: userInfo)
    return try impl.unbox(root, as: type, path: [])
  }
}
