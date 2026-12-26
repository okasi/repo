// HPKE (RFC 9180, base mode) from iOS 17's CryptoKit, on top of iOS 16's key agreement, HKDF and AEADs.
import CryptoKit
import Foundation

public protocol HPKEDiffieHellmanPublicKey { func okEncapsulate(_ s: HPKE.Ciphersuite) throws -> (secret: Data, sent: Data) }
public protocol HPKEDiffieHellmanPrivateKey { func okDecapsulate(_ s: HPKE.Ciphersuite, _ sent: Data) throws -> Data }
public enum HPKE {
  public enum KEM: CaseIterable, Hashable, Sendable { case P256_HKDF_SHA256, P384_HKDF_SHA384, P521_HKDF_SHA512, Curve25519_HKDF_SHA256
    var id: UInt16 { switch self { case .P256_HKDF_SHA256: return 0x10; case .P384_HKDF_SHA384: return 0x11; case .P521_HKDF_SHA512: return 0x12; case .Curve25519_HKDF_SHA256: return 0x20 } }
    var kdf: KDF { switch self { case .P384_HKDF_SHA384: return .HKDF_SHA384; case .P521_HKDF_SHA512: return .HKDF_SHA512; default: return .HKDF_SHA256 } } }
  public enum KDF: CaseIterable, Hashable, Sendable { case HKDF_SHA256, HKDF_SHA384, HKDF_SHA512
    var id: UInt16 { self == .HKDF_SHA256 ? 1 : self == .HKDF_SHA384 ? 2 : 3 }
    var size: Int { self == .HKDF_SHA256 ? 32 : self == .HKDF_SHA384 ? 48 : 64 }
    func extract(_ salt: Data, _ ikm: Data) -> Data { let k = SymmetricKey(data: ikm)
      switch self { case .HKDF_SHA256: return Data(HKDF<SHA256>.extract(inputKeyMaterial: k, salt: salt)); case .HKDF_SHA384: return Data(HKDF<SHA384>.extract(inputKeyMaterial: k, salt: salt)); case .HKDF_SHA512: return Data(HKDF<SHA512>.extract(inputKeyMaterial: k, salt: salt)) } }
    func expand(_ prk: Data, _ info: Data, _ n: Int) -> Data { let k: SymmetricKey
      switch self { case .HKDF_SHA256: k = HKDF<SHA256>.expand(pseudoRandomKey: prk, info: info, outputByteCount: n); case .HKDF_SHA384: k = HKDF<SHA384>.expand(pseudoRandomKey: prk, info: info, outputByteCount: n); case .HKDF_SHA512: k = HKDF<SHA512>.expand(pseudoRandomKey: prk, info: info, outputByteCount: n) }
      return k.withUnsafeBytes { Data($0) } }
    func labeledExtract(_ suite: Data, _ salt: Data, _ label: String, _ ikm: Data) -> Data { extract(salt, Data("HPKE-v1".utf8) + suite + Data(label.utf8) + ikm) }
    func labeledExpand(_ suite: Data, _ prk: Data, _ label: String, _ info: Data, _ n: Int) -> Data { expand(prk, OKBytes(UInt16(n)) + Data("HPKE-v1".utf8) + suite + Data(label.utf8) + info, n) } }
  public enum AEAD: CaseIterable, Hashable, Sendable { case AES_GCM_128, AES_GCM_256, chaChaPoly, exportOnly
    var id: UInt16 { switch self { case .AES_GCM_128: return 1; case .AES_GCM_256: return 2; case .chaChaPoly: return 3; case .exportOnly: return 0xffff } }
    var keySize: Int { self == .AES_GCM_128 ? 16 : self == .exportOnly ? 0 : 32 } }
  public struct Ciphersuite: Sendable { public let kem: KEM, kdf: KDF, aead: AEAD
    public init(kem: KEM, kdf: KDF, aead: AEAD) { self.kem = kem; self.kdf = kdf; self.aead = aead }
    public static let P256_SHA256_AES_GCM_256 = Ciphersuite(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256)
    public static let P384_SHA384_AES_GCM_256 = Ciphersuite(kem: .P384_HKDF_SHA384, kdf: .HKDF_SHA384, aead: .AES_GCM_256)
    public static let P521_SHA512_AES_GCM_256 = Ciphersuite(kem: .P521_HKDF_SHA512, kdf: .HKDF_SHA512, aead: .AES_GCM_256)
    public static let Curve25519_SHA256_ChachaPoly = Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly)
    var id: Data { Data("HPKE".utf8) + OKBytes(kem.id) + OKBytes(kdf.id) + OKBytes(aead.id) }
    /// The KEM's shared secret out of the raw key agreement and what both sides saw.
    func shared(_ dh: Data, _ sent: Data, _ recipient: Data) -> Data { let k = kem.kdf, s = Data("KEM".utf8) + OKBytes(kem.id)
      return k.labeledExpand(s, k.labeledExtract(s, Data(), "eae_prk", dh), "shared_secret", sent + recipient, k.size) } }
  public enum Errors: Error { case inconsistentParameters, inconsistentCiphersuiteAndKey, exportOnlyMode, inconsistentPSKInputs, expectedPSK, unexpectedPSK, outOfRangeSequenceNumber, ciphertextTooShort }

  struct Context { let suite: Ciphersuite, key: SymmetricKey, base: Data; var n: UInt64 = 0
    init(_ s: Ciphersuite, _ secret: Data, _ info: Data) { suite = s
      let context = Data([0]) + s.kdf.labeledExtract(s.id, Data(), "psk_id_hash", Data()) + s.kdf.labeledExtract(s.id, Data(), "info_hash", info)
      let k = s.kdf.labeledExtract(s.id, secret, "secret", Data())
      key = SymmetricKey(data: s.aead.keySize == 0 ? Data() : s.kdf.labeledExpand(s.id, k, "key", context, s.aead.keySize)); base = s.kdf.labeledExpand(s.id, k, "base_nonce", context, 12) }
    mutating func nonce() throws -> Data { guard n < .max else { throw Errors.outOfRangeSequenceNumber }
      var b = base; for i in 0..<8 { b[b.startIndex + 11 - i] ^= UInt8(truncatingIfNeeded: n >> (8 * UInt64(i))) }; return b }
    mutating func seal(_ m: some DataProtocol, _ aad: some DataProtocol) throws -> Data { let x = try nonce(), out: Data
      switch suite.aead { case .exportOnly: throw Errors.exportOnlyMode
      case .chaChaPoly: let b = try ChaChaPoly.seal(m, using: key, nonce: .init(data: x), authenticating: aad); out = b.ciphertext + b.tag
      default: let b = try AES.GCM.seal(m, using: key, nonce: .init(data: x), authenticating: aad); out = b.ciphertext + b.tag }
      n += 1; return out }
    mutating func open(_ c: some DataProtocol, _ aad: some DataProtocol) throws -> Data { let x = try nonce(), d = Data(c), out: Data; guard d.count >= 16 else { throw Errors.ciphertextTooShort }
      switch suite.aead { case .exportOnly: throw Errors.exportOnlyMode
      case .chaChaPoly: out = try ChaChaPoly.open(.init(nonce: .init(data: x), ciphertext: d.dropLast(16), tag: d.suffix(16)), using: key, authenticating: aad)
      default: out = try AES.GCM.open(.init(nonce: .init(data: x), ciphertext: d.dropLast(16), tag: d.suffix(16)), using: key, authenticating: aad) }
      n += 1; return out } }
  public struct Sender { var c: Context; public let encapsulatedKey: Data
    public init<PK: HPKEDiffieHellmanPublicKey>(recipientKey: PK, ciphersuite: Ciphersuite, info: Data) throws { let (s, e) = try recipientKey.okEncapsulate(ciphersuite); encapsulatedKey = e; c = Context(ciphersuite, s, info) }
    public mutating func seal<M: DataProtocol, A: DataProtocol>(_ m: M, authenticating aad: A) throws -> Data { try c.seal(m, aad) }
    public mutating func seal<M: DataProtocol>(_ m: M) throws -> Data { try c.seal(m, Data()) } }
  public struct Recipient { var c: Context
    public init<SK: HPKEDiffieHellmanPrivateKey>(privateKey: SK, ciphersuite: Ciphersuite, info: Data, encapsulatedKey: Data) throws { c = Context(ciphersuite, try privateKey.okDecapsulate(ciphersuite, encapsulatedKey), info) }
    public mutating func open<C: DataProtocol, A: DataProtocol>(_ m: C, authenticating aad: A) throws -> Data { try c.open(m, aad) }
    public mutating func open<C: DataProtocol>(_ m: C) throws -> Data { try c.open(m, Data()) } }
}
func OKBytes(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 255)]) }
extension SharedSecret { var okData: Data { withUnsafeBytes { Data($0) } } }
func okNeed(_ s: HPKE.Ciphersuite, _ k: HPKE.KEM) throws { if s.kem != k { throw HPKE.Errors.inconsistentCiphersuiteAndKey } }

extension Curve25519.KeyAgreement.PublicKey: HPKEDiffieHellmanPublicKey { public func okEncapsulate(_ s: HPKE.Ciphersuite) throws -> (secret: Data, sent: Data) { try okNeed(s, .Curve25519_HKDF_SHA256)
  let e = Curve25519.KeyAgreement.PrivateKey(), sent = e.publicKey.rawRepresentation; return (s.shared(try e.sharedSecretFromKeyAgreement(with: self).okData, sent, rawRepresentation), sent) } }
extension Curve25519.KeyAgreement.PrivateKey: HPKEDiffieHellmanPrivateKey { public func okDecapsulate(_ s: HPKE.Ciphersuite, _ sent: Data) throws -> Data { try okNeed(s, .Curve25519_HKDF_SHA256)
  return s.shared(try sharedSecretFromKeyAgreement(with: .init(rawRepresentation: sent)).okData, sent, publicKey.rawRepresentation) } }
extension P256.KeyAgreement.PublicKey: HPKEDiffieHellmanPublicKey { public func okEncapsulate(_ s: HPKE.Ciphersuite) throws -> (secret: Data, sent: Data) { try okNeed(s, .P256_HKDF_SHA256)
  let e = P256.KeyAgreement.PrivateKey(compactRepresentable: false), sent = e.publicKey.x963Representation; return (s.shared(try e.sharedSecretFromKeyAgreement(with: self).okData, sent, x963Representation), sent) } }
extension P256.KeyAgreement.PrivateKey: HPKEDiffieHellmanPrivateKey { public func okDecapsulate(_ s: HPKE.Ciphersuite, _ sent: Data) throws -> Data { try okNeed(s, .P256_HKDF_SHA256)
  return s.shared(try sharedSecretFromKeyAgreement(with: .init(x963Representation: sent)).okData, sent, publicKey.x963Representation) } }
extension P384.KeyAgreement.PublicKey: HPKEDiffieHellmanPublicKey { public func okEncapsulate(_ s: HPKE.Ciphersuite) throws -> (secret: Data, sent: Data) { try okNeed(s, .P384_HKDF_SHA384)
  let e = P384.KeyAgreement.PrivateKey(compactRepresentable: false), sent = e.publicKey.x963Representation; return (s.shared(try e.sharedSecretFromKeyAgreement(with: self).okData, sent, x963Representation), sent) } }
extension P384.KeyAgreement.PrivateKey: HPKEDiffieHellmanPrivateKey { public func okDecapsulate(_ s: HPKE.Ciphersuite, _ sent: Data) throws -> Data { try okNeed(s, .P384_HKDF_SHA384)
  return s.shared(try sharedSecretFromKeyAgreement(with: .init(x963Representation: sent)).okData, sent, publicKey.x963Representation) } }
extension P521.KeyAgreement.PublicKey: HPKEDiffieHellmanPublicKey { public func okEncapsulate(_ s: HPKE.Ciphersuite) throws -> (secret: Data, sent: Data) { try okNeed(s, .P521_HKDF_SHA512)
  let e = P521.KeyAgreement.PrivateKey(compactRepresentable: false), sent = e.publicKey.x963Representation; return (s.shared(try e.sharedSecretFromKeyAgreement(with: self).okData, sent, x963Representation), sent) } }
extension P521.KeyAgreement.PrivateKey: HPKEDiffieHellmanPrivateKey { public func okDecapsulate(_ s: HPKE.Ciphersuite, _ sent: Data) throws -> Data { try okNeed(s, .P521_HKDF_SHA512)
  return s.shared(try sharedSecretFromKeyAgreement(with: .init(x963Representation: sent)).okData, sent, publicKey.x963Representation) } }
