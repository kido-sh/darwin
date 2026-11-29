/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift CryptoKit.framework overlay backed by CommonCrypto
 * (SHA-256) and LibreSSL libcrypto (NIST P-256 EC/ECDSA).
 */
import Foundation
import KidoCryptoKitShim

@inline(__always)
private func _zeroizeArray(_ array: inout [UInt8]) {
  array.withUnsafeMutableBytes { buf in
    kido_ck_zeroize(buf.baseAddress, buf.count)
  }
}

@inline(__always)
private func _ctEqual(_ a: UnsafeRawBufferPointer, _ b: UnsafeRawBufferPointer) -> Bool {
  guard a.count == b.count else { return false }
  return kido_ck_ct_equal(a.baseAddress, b.baseAddress, a.count)
}

private final class _SecretBytesBox {
  var bytes: [UInt8]

  init(bytes: [UInt8]) {
    self.bytes = bytes
  }

  deinit {
    _zeroizeArray(&bytes)
  }
}

public enum CryptoKitError: Error {
  case incorrectKeySize
  case incorrectParameterSize
  case authenticationFailure
  case underlyingCoreCryptoError(error: Int32)
}

public protocol Digest: Hashable, ContiguousBytes, Sequence where Element == UInt8 {
  static var byteCount: Int { get }
}

public protocol HashFunction {
  associatedtype Digest: CryptoKit.Digest
  static var blockByteCount: Int { get }
  init()
  mutating func update(bufferPointer: UnsafeRawBufferPointer)
  func finalize() -> Self.Digest
}

extension HashFunction {
  public mutating func update<D: DataProtocol>(data: D) {
    for region in data.regions {
      region.withUnsafeBytes { buf in
        self.update(bufferPointer: buf)
      }
    }
  }

  public static func hash<D: DataProtocol>(data: D) -> Self.Digest {
    var h = Self()
    h.update(data: data)
    return h.finalize()
  }
}

public struct SHA256Digest: Digest, ContiguousBytes, Sequence, Equatable, Hashable {
  public static var byteCount: Int { 32 }
  internal let bytes: [UInt8]

  internal init(bytes: [UInt8]) {
    self.bytes = bytes
  }

  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try bytes.withUnsafeBytes(body)
  }

  public func makeIterator() -> IndexingIterator<[UInt8]> {
    bytes.makeIterator()
  }

  public static func == (lhs: SHA256Digest, rhs: SHA256Digest) -> Bool {
    lhs.bytes.withUnsafeBytes { a in
      rhs.bytes.withUnsafeBytes { b in
        _ctEqual(a, b)
      }
    }
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(bytes)
  }
}

private final class _SHA256Box {
  var storage: [UInt8]

  init() {
    storage = [UInt8](repeating: 0, count: Int(KIDO_SHA256_CTX_SIZE))
    storage.withUnsafeMutableBytes { buf in
      kido_ck_sha256_init(buf.baseAddress!)
    }
  }

  init(copying other: _SHA256Box) {
    storage = other.storage
  }

  deinit {
    _zeroizeArray(&storage)
  }
}

public struct SHA256: HashFunction {
  public typealias Digest = SHA256Digest
  public static var blockByteCount: Int { 64 }
  public static var byteCount: Int { 32 }

  private var box: _SHA256Box

  public init() {
    box = _SHA256Box()
  }

  public mutating func update(bufferPointer: UnsafeRawBufferPointer) {
    if !isKnownUniquelyReferenced(&box) {
      box = _SHA256Box(copying: box)
    }
    box.storage.withUnsafeMutableBytes { dst in
      kido_ck_sha256_update(dst.baseAddress!, bufferPointer.baseAddress, bufferPointer.count)
    }
  }

  public func finalize() -> SHA256Digest {
    var out = [UInt8](repeating: 0, count: 32)
    box.storage.withUnsafeBytes { src in
      out.withUnsafeMutableBufferPointer { dst in
        kido_ck_sha256_final(src.baseAddress!, dst.baseAddress!)
      }
    }
    return SHA256Digest(bytes: out)
  }
}

public struct SymmetricKey: ContiguousBytes, Equatable {
  private let box: _SecretBytesBox

  public init<D: ContiguousBytes>(data: D) {
    let copied = data.withUnsafeBytes { Array($0) }
    self.box = _SecretBytesBox(bytes: copied)
  }

  public var bitCount: Int { box.bytes.count * 8 }

  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try box.bytes.withUnsafeBytes(body)
  }

  public static func == (lhs: SymmetricKey, rhs: SymmetricKey) -> Bool {
    lhs.box.bytes.withUnsafeBytes { a in
      rhs.box.bytes.withUnsafeBytes { b in
        _ctEqual(a, b)
      }
    }
  }
}

public struct HashedAuthenticationCode<H: HashFunction>: ContiguousBytes, Equatable, Sequence {
  public var byteCount: Int { bytes.count }
  internal let bytes: [UInt8]

  internal init(bytes: [UInt8]) {
    self.bytes = bytes
  }

  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try bytes.withUnsafeBytes(body)
  }

  public func makeIterator() -> IndexingIterator<[UInt8]> {
    bytes.makeIterator()
  }

  public static func == (lhs: HashedAuthenticationCode<H>, rhs: HashedAuthenticationCode<H>) -> Bool {
    lhs.bytes.withUnsafeBytes { a in
      rhs.bytes.withUnsafeBytes { b in
        _ctEqual(a, b)
      }
    }
  }
}

public struct HMAC<H: HashFunction> {
  internal static func computeBuffer(_ buffer: UnsafeRawBufferPointer, using key: SymmetricKey) -> [UInt8] {
    let blockSize = H.blockByteCount
    var keyBlock = key.withUnsafeBytes { Array($0) }
    defer { _zeroizeArray(&keyBlock) }

    if keyBlock.count > blockSize {
      var kh = H()
      keyBlock.withUnsafeBytes { kh.update(bufferPointer: $0) }
      let hashedKey = kh.finalize().withUnsafeBytes { Array($0) }
      _zeroizeArray(&keyBlock)
      keyBlock = hashedKey
    }
    if keyBlock.count < blockSize {
      keyBlock.append(contentsOf: repeatElement(UInt8(0), count: blockSize - keyBlock.count))
    }

    var ipad = [UInt8](repeating: 0, count: blockSize)
    var opad = [UInt8](repeating: 0, count: blockSize)
    defer {
      _zeroizeArray(&ipad)
      _zeroizeArray(&opad)
    }
    for i in 0..<blockSize {
      ipad[i] = keyBlock[i] ^ 0x36
      opad[i] = keyBlock[i] ^ 0x5c
    }

    var inner = H()
    ipad.withUnsafeBytes { inner.update(bufferPointer: $0) }
    inner.update(bufferPointer: buffer)
    var innerDigest = inner.finalize().withUnsafeBytes { Array($0) }
    defer { _zeroizeArray(&innerDigest) }

    var outer = H()
    opad.withUnsafeBytes { outer.update(bufferPointer: $0) }
    innerDigest.withUnsafeBytes { outer.update(bufferPointer: $0) }
    return outer.finalize().withUnsafeBytes { Array($0) }
  }

  private static func computeBytes<D: DataProtocol>(for data: D, using key: SymmetricKey) -> [UInt8] {
    let blockSize = H.blockByteCount
    var keyBlock = key.withUnsafeBytes { Array($0) }
    defer { _zeroizeArray(&keyBlock) }

    if keyBlock.count > blockSize {
      var kh = H()
      keyBlock.withUnsafeBytes { kh.update(bufferPointer: $0) }
      let hashedKey = kh.finalize().withUnsafeBytes { Array($0) }
      _zeroizeArray(&keyBlock)
      keyBlock = hashedKey
    }
    if keyBlock.count < blockSize {
      keyBlock.append(contentsOf: repeatElement(UInt8(0), count: blockSize - keyBlock.count))
    }

    var ipad = [UInt8](repeating: 0, count: blockSize)
    var opad = [UInt8](repeating: 0, count: blockSize)
    defer {
      _zeroizeArray(&ipad)
      _zeroizeArray(&opad)
    }
    for i in 0..<blockSize {
      ipad[i] = keyBlock[i] ^ 0x36
      opad[i] = keyBlock[i] ^ 0x5c
    }

    var inner = H()
    ipad.withUnsafeBytes { inner.update(bufferPointer: $0) }
    for region in data.regions {
      region.withUnsafeBytes { inner.update(bufferPointer: $0) }
    }
    var innerDigest = inner.finalize().withUnsafeBytes { Array($0) }
    defer { _zeroizeArray(&innerDigest) }

    var outer = H()
    opad.withUnsafeBytes { outer.update(bufferPointer: $0) }
    innerDigest.withUnsafeBytes { outer.update(bufferPointer: $0) }
    return outer.finalize().withUnsafeBytes { Array($0) }
  }

  public static func authenticationCode<D: DataProtocol>(
    for data: D,
    using key: SymmetricKey
  ) -> HashedAuthenticationCode<H> {
    HashedAuthenticationCode<H>(bytes: computeBytes(for: data, using: key))
  }

  public static func isValidAuthenticationCode<C: ContiguousBytes, D: DataProtocol>(
    _ authenticationCode: C,
    authenticating authenticatedData: D,
    using key: SymmetricKey
  ) -> Bool {
    var expected = computeBytes(for: authenticatedData, using: key)
    defer { _zeroizeArray(&expected) }
    return authenticationCode.withUnsafeBytes { actual in
      expected.withUnsafeBytes { exp in
        _ctEqual(actual, exp)
      }
    }
  }
}

public struct HKDF<H: HashFunction> {
  public static func deriveKey<Salt: DataProtocol, Info: DataProtocol>(
    inputKeyMaterial: SymmetricKey,
    salt: Salt,
    info: Info,
    outputByteCount: Int
  ) -> SymmetricKey {
    let hashLen = H.Digest.byteCount
    precondition(
      outputByteCount >= 0 && outputByteCount <= 255 * hashLen,
      "HKDF outputByteCount out of RFC 5869 bounds"
    )
    if outputByteCount == 0 {
      return SymmetricKey(data: [UInt8]())
    }

    var saltBytes: [UInt8]
    if salt.isEmpty {
      saltBytes = [UInt8](repeating: 0, count: hashLen)
    } else {
      saltBytes = Array(salt)
    }
    defer { _zeroizeArray(&saltBytes) }

    var ikmBytes = inputKeyMaterial.withUnsafeBytes { Array($0) }
    defer { _zeroizeArray(&ikmBytes) }

    let saltKey = SymmetricKey(data: saltBytes)
    var prkBytes = ikmBytes.withUnsafeBytes { HMAC<H>.computeBuffer($0, using: saltKey) }
    defer { _zeroizeArray(&prkBytes) }
    let prk = SymmetricKey(data: prkBytes)

    let infoBytes = Array(info)
    var okm: [UInt8] = []
    okm.reserveCapacity(outputByteCount)
    defer { _zeroizeArray(&okm) }

    var prev: [UInt8] = []
    defer { _zeroizeArray(&prev) }

    var counter: UInt8 = 1
    while okm.count < outputByteCount {
      var blockBytes: [UInt8] = []
      blockBytes.reserveCapacity(prev.count + infoBytes.count + 1)
      defer { _zeroizeArray(&blockBytes) }

      if !prev.isEmpty {
        blockBytes.append(contentsOf: prev)
      }
      if !infoBytes.isEmpty {
        blockBytes.append(contentsOf: infoBytes)
      }
      blockBytes.append(counter)
      let nextPrev = blockBytes.withUnsafeBytes { HMAC<H>.computeBuffer($0, using: prk) }
      _zeroizeArray(&prev)
      prev = nextPrev
      let need = min(prev.count, outputByteCount - okm.count)
      okm.append(contentsOf: prev.prefix(need))
      if counter == 255 {
        break
      }
      counter &+= 1
    }
    return SymmetricKey(data: okm)
  }
}

public enum P256 {
  public enum KeyAgreement {
    public struct PublicKey {
      private let x963Bytes: [UInt8]

      internal init(x963Bytes: [UInt8]) {
        self.x963Bytes = x963Bytes
      }

      public var x963Representation: Data {
        Data(x963Bytes)
      }
    }

    public struct PrivateKey {
      private let box: _SecretBytesBox

      public init<D: ContiguousBytes>(rawRepresentation: D) throws {
        var raw = rawRepresentation.withUnsafeBytes { Array($0) }
        guard raw.count == 32 else {
          _zeroizeArray(&raw)
          throw CryptoKitError.incorrectKeySize
        }
        let rc = raw.withUnsafeBufferPointer { kido_ck_p256_validate_priv($0.baseAddress!) }
        guard rc == 0 else {
          _zeroizeArray(&raw)
          throw CryptoKitError.incorrectParameterSize
        }
        self.box = _SecretBytesBox(bytes: raw)
      }

      public var publicKey: P256.KeyAgreement.PublicKey {
        var out = [UInt8](repeating: 0, count: 65)
        let rc = box.bytes.withUnsafeBufferPointer { priv in
          out.withUnsafeMutableBufferPointer { dst in
            kido_ck_p256_pub_x963(priv.baseAddress!, dst.baseAddress!)
          }
        }
        precondition(rc == 0, "P256 public key derivation failed")
        return P256.KeyAgreement.PublicKey(x963Bytes: out)
      }
    }
  }

  public enum Signing {
    public struct ECDSASignature {
      private let derBytes: [UInt8]

      internal init(derBytes: [UInt8]) {
        self.derBytes = derBytes
      }

      public var derRepresentation: Data {
        Data(derBytes)
      }
    }

    public struct PublicKey {
      private let derBytes: [UInt8]

      internal init(derBytes: [UInt8]) {
        self.derBytes = derBytes
      }

      public var derRepresentation: Data {
        Data(derBytes)
      }
    }

    public struct PrivateKey {
      private let box: _SecretBytesBox

      public init(compactRepresentable: Bool = true) {
        var out = [UInt8](repeating: 0, count: 32)
        let rc = out.withUnsafeMutableBufferPointer { dst in
          kido_ck_p256_generate_priv(compactRepresentable, dst.baseAddress!)
        }
        precondition(rc == 0, "P256 private key generation failed")
        self.box = _SecretBytesBox(bytes: out)
      }

      public init<D: ContiguousBytes>(rawRepresentation: D) throws {
        var raw = rawRepresentation.withUnsafeBytes { Array($0) }
        guard raw.count == 32 else {
          _zeroizeArray(&raw)
          throw CryptoKitError.incorrectKeySize
        }
        let rc = raw.withUnsafeBufferPointer { kido_ck_p256_validate_priv($0.baseAddress!) }
        guard rc == 0 else {
          _zeroizeArray(&raw)
          throw CryptoKitError.incorrectParameterSize
        }
        self.box = _SecretBytesBox(bytes: raw)
      }

      public var rawRepresentation: Data {
        Data(box.bytes)
      }

      public var publicKey: P256.Signing.PublicKey {
        var out = [UInt8](repeating: 0, count: 128)
        var outLen = 0
        let rc = box.bytes.withUnsafeBufferPointer { priv in
          out.withUnsafeMutableBufferPointer { dst in
            kido_ck_p256_pub_spki_der(priv.baseAddress!, dst.baseAddress!, dst.count, &outLen)
          }
        }
        precondition(rc == 0 && outLen > 0, "P256 public key derivation failed")
        return P256.Signing.PublicKey(derBytes: Array(out.prefix(outLen)))
      }

      public func signature<D: DataProtocol>(for data: D) throws -> P256.Signing.ECDSASignature {
        let digest = SHA256.hash(data: data)
        let digestBytes = digest.withUnsafeBytes { Array($0) }
        var sigBuf = [UInt8](repeating: 0, count: 128)
        var sigLen = 0
        let rc = box.bytes.withUnsafeBufferPointer { priv in
          digestBytes.withUnsafeBufferPointer { dig in
            sigBuf.withUnsafeMutableBufferPointer { dst in
              kido_ck_p256_ecdsa_sign_der(
                priv.baseAddress!,
                dig.baseAddress!,
                dst.baseAddress!,
                dst.count,
                &sigLen
              )
            }
          }
        }
        guard rc == 0 && sigLen > 0 else {
          throw CryptoKitError.underlyingCoreCryptoError(error: rc)
        }
        return P256.Signing.ECDSASignature(derBytes: Array(sigBuf.prefix(sigLen)))
      }
    }
  }
}
