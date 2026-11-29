/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room Swift CryptoKit.framework overlay backed by CommonCrypto
 * (SHA-256) and LibreSSL libcrypto (NIST P-256 EC/ECDSA).
 */
import Foundation
import KidoCryptoKitShim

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
  static var byteCount: Int { get }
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
    guard lhs.bytes.count == rhs.bytes.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<lhs.bytes.count {
      diff |= lhs.bytes[i] ^ rhs.bytes[i]
    }
    return diff == 0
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
  internal let bytes: [UInt8]

  public init<D: ContiguousBytes>(data: D) {
    self.bytes = data.withUnsafeBytes { Array($0) }
  }

  public var bitCount: Int { bytes.count * 8 }

  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try bytes.withUnsafeBytes(body)
  }

  public static func == (lhs: SymmetricKey, rhs: SymmetricKey) -> Bool {
    guard lhs.bytes.count == rhs.bytes.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<lhs.bytes.count {
      diff |= lhs.bytes[i] ^ rhs.bytes[i]
    }
    return diff == 0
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
    guard lhs.bytes.count == rhs.bytes.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<lhs.bytes.count {
      diff |= lhs.bytes[i] ^ rhs.bytes[i]
    }
    return diff == 0
  }
}

public struct HMAC<H: HashFunction> {
  private static func computeBytes<D: DataProtocol>(for data: D, using key: SymmetricKey) -> [UInt8] {
    let blockSize = H.blockByteCount
    var keyBlock = key.withUnsafeBytes { Array($0) }
    if keyBlock.count > blockSize {
      var kh = H()
      keyBlock.withUnsafeBytes { kh.update(bufferPointer: $0) }
      keyBlock = kh.finalize().withUnsafeBytes { Array($0) }
    }
    if keyBlock.count < blockSize {
      keyBlock.append(contentsOf: repeatElement(UInt8(0), count: blockSize - keyBlock.count))
    }

    var ipad = [UInt8](repeating: 0, count: blockSize)
    var opad = [UInt8](repeating: 0, count: blockSize)
    for i in 0..<blockSize {
      ipad[i] = keyBlock[i] ^ 0x36
      opad[i] = keyBlock[i] ^ 0x5c
    }

    var inner = H()
    ipad.withUnsafeBytes { inner.update(bufferPointer: $0) }
    for region in data.regions {
      region.withUnsafeBytes { inner.update(bufferPointer: $0) }
    }
    let innerDigest = inner.finalize().withUnsafeBytes { Array($0) }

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
    let expected = computeBytes(for: authenticatedData, using: key)
    return authenticationCode.withUnsafeBytes { actual in
      guard actual.count == expected.count else { return false }
      var diff: UInt8 = 0
      for i in 0..<expected.count {
        diff |= actual[i] ^ expected[i]
      }
      return diff == 0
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
    if outputByteCount <= 0 {
      return SymmetricKey(data: [UInt8]())
    }
    let hashLen = H.Digest.byteCount
    let saltBytes: [UInt8]
    if salt.isEmpty {
      saltBytes = [UInt8](repeating: 0, count: hashLen)
    } else {
      saltBytes = Array(salt)
    }
    let ikmBytes = inputKeyMaterial.withUnsafeBytes { Array($0) }
    let prkMAC = HMAC<H>.authenticationCode(for: Data(ikmBytes), using: SymmetricKey(data: saltBytes))
    let prk = SymmetricKey(data: prkMAC)

    let infoBytes = Array(info)
    var okm: [UInt8] = []
    okm.reserveCapacity(outputByteCount)
    var prev: [UInt8] = []
    var counter: UInt8 = 1
    while okm.count < outputByteCount {
      var blockBytes: [UInt8] = []
      blockBytes.reserveCapacity(prev.count + infoBytes.count + 1)
      if !prev.isEmpty {
        blockBytes.append(contentsOf: prev)
      }
      if !infoBytes.isEmpty {
        blockBytes.append(contentsOf: infoBytes)
      }
      blockBytes.append(counter)
      let mac = HMAC<H>.authenticationCode(for: Data(blockBytes), using: prk)
      prev = mac.withUnsafeBytes { Array($0) }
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
      private let privBytes: [UInt8]

      public init<D: ContiguousBytes>(rawRepresentation: D) throws {
        let raw = rawRepresentation.withUnsafeBytes { Array($0) }
        guard raw.count == 32 else {
          throw CryptoKitError.incorrectKeySize
        }
        let rc = raw.withUnsafeBufferPointer { kido_ck_p256_validate_priv($0.baseAddress!) }
        guard rc == 0 else {
          throw CryptoKitError.incorrectParameterSize
        }
        self.privBytes = raw
      }

      public var publicKey: P256.KeyAgreement.PublicKey {
        var out = [UInt8](repeating: 0, count: 65)
        privBytes.withUnsafeBufferPointer { priv in
          out.withUnsafeMutableBufferPointer { dst in
            _ = kido_ck_p256_pub_x963(priv.baseAddress!, dst.baseAddress!)
          }
        }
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
      private let privBytes: [UInt8]

      public init(compactRepresentable: Bool = true) {
        _ = compactRepresentable
        var out = [UInt8](repeating: 0, count: 32)
        out.withUnsafeMutableBufferPointer { dst in
          _ = kido_ck_p256_generate_priv(dst.baseAddress!)
        }
        self.privBytes = out
      }

      public init<D: ContiguousBytes>(rawRepresentation: D) throws {
        let raw = rawRepresentation.withUnsafeBytes { Array($0) }
        guard raw.count == 32 else {
          throw CryptoKitError.incorrectKeySize
        }
        let rc = raw.withUnsafeBufferPointer { kido_ck_p256_validate_priv($0.baseAddress!) }
        guard rc == 0 else {
          throw CryptoKitError.incorrectParameterSize
        }
        self.privBytes = raw
      }

      public var rawRepresentation: Data {
        Data(privBytes)
      }

      public var publicKey: P256.Signing.PublicKey {
        var out = [UInt8](repeating: 0, count: 128)
        var outLen = 0
        let rc = privBytes.withUnsafeBufferPointer { priv in
          out.withUnsafeMutableBufferPointer { dst in
            kido_ck_p256_pub_spki_der(priv.baseAddress!, dst.baseAddress!, dst.count, &outLen)
          }
        }
        if rc == 0 && outLen > 0 {
          return P256.Signing.PublicKey(derBytes: Array(out.prefix(outLen)))
        }
        return P256.Signing.PublicKey(derBytes: [])
      }

      public func signature<D: DataProtocol>(for data: D) throws -> P256.Signing.ECDSASignature {
        let digest = SHA256.hash(data: data)
        let digestBytes = digest.withUnsafeBytes { Array($0) }
        var sigBuf = [UInt8](repeating: 0, count: 128)
        var sigLen = 0
        let rc = privBytes.withUnsafeBufferPointer { priv in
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
