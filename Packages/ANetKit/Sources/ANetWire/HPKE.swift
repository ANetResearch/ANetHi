import Foundation
import CryptoKit

/// An HPKE sender context (RFC 9180 base mode). Not thread safe: the sequence number advances on every `seal`.
public protocol HPKESender: AnyObject {
    var enc: [UInt8] { get }
    func seal(aad: [UInt8], plaintext: [UInt8]) throws -> [UInt8]
    func export(context: [UInt8], length: Int) throws -> [UInt8]
}

public protocol HPKERecipient: AnyObject {
    func open(aad: [UInt8], ciphertext: [UInt8]) throws -> [UInt8]
    func export(context: [UInt8], length: Int) throws -> [UInt8]
}

/// Suite 1 = DHKEM(X25519, HKDF-SHA256) / HKDF-SHA256 / ChaCha20-Poly1305. The ephemeral key is injected by the caller
/// (D5: CryptoKit's own HPKE cannot take one, so vector seals could not be reproduced).
public protocol HPKEProvider: Sendable {
    func newSender(recipientPub: [UInt8], info: [UInt8], ephemeral: [UInt8]) throws -> HPKESender
    func newRecipient(skR: [UInt8], enc: [UInt8], info: [UInt8]) throws -> HPKERecipient
}

public struct RFC9180Suite1: HPKEProvider {
    public init() {}
    static let kemID: UInt16 = 0x0020, kdfID: UInt16 = 0x0001, aeadID: UInt16 = 0x0003
    static let nk = 32, nn = 12, nh = 32

    static func i2osp(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }
    static let kemSuite: [UInt8] = Array("KEM".utf8) + i2osp(kemID)
    static let hpkeSuite: [UInt8] = Array("HPKE".utf8) + i2osp(kemID) + i2osp(kdfID) + i2osp(aeadID)
    static let v1 = Array("HPKE-v1".utf8)

    static func labeledExtract(suite: [UInt8], salt: [UInt8], label: String, ikm: [UInt8]) -> [UInt8] {
        HKDF256.extract(salt: salt, ikm: v1 + suite + Array(label.utf8) + ikm)
    }
    static func labeledExpand(suite: [UInt8], prk: [UInt8], label: String, info: [UInt8], length: Int) throws -> [UInt8] {
        try HKDF256.expand(prk: prk, info: i2osp(UInt16(length)) + v1 + suite + Array(label.utf8) + info, length: length)
    }

    /// RFC 9180 DeriveKeyPair for X25519: the private key bytes and the public key.
    public static func deriveKeyPair(ikm: [UInt8]) throws -> (sk: [UInt8], pk: [UInt8]) {
        let prk = labeledExtract(suite: kemSuite, salt: [], label: "dkp_prk", ikm: ikm)
        let sk = try labeledExpand(suite: kemSuite, prk: prk, label: "sk", info: [], length: 32)
        return (sk, try publicKey(sk: sk))
    }

    public static func publicKey(sk: [UInt8]) throws -> [UInt8] {
        guard sk.count == 32, let k = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: sk) else { throw WireError.invalid("x25519 private key") }
        return Array(k.publicKey.rawRepresentation)
    }

    static func dh(sk: [UInt8], pk: [UInt8]) throws -> [UInt8] {
        guard sk.count == 32, pk.count == 32,
              let s = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: sk),
              let p = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: pk),
              let ss = try? s.sharedSecretFromKeyAgreement(with: p) else { throw WireError.decrypt("x25519 agreement failed") }
        let out = ss.withUnsafeBytes { Array($0) }
        // RFC 9180 section 7.1.4: refuse an all-zero DH output (low-order point), whatever CryptoKit did.
        guard out.contains(where: { $0 != 0 }) else { throw WireError.decrypt("x25519 low-order point") }
        return out
    }

    static func sharedSecret(dh: [UInt8], kemContext: [UInt8]) throws -> [UInt8] {
        let prk = labeledExtract(suite: kemSuite, salt: [], label: "eae_prk", ikm: dh)
        return try labeledExpand(suite: kemSuite, prk: prk, label: "shared_secret", info: kemContext, length: 32)
    }

    final class Context: HPKESender, HPKERecipient, @unchecked Sendable {
        let enc: [UInt8]
        let key: SymmetricKey
        let baseNonce: [UInt8]
        let exporterSecret: [UInt8]
        var seq: UInt64 = 0
        init(enc: [UInt8], sharedSecret: [UInt8], info: [UInt8]) throws {
            self.enc = enc
            let s = RFC9180Suite1.hpkeSuite
            let pskIDHash = RFC9180Suite1.labeledExtract(suite: s, salt: [], label: "psk_id_hash", ikm: [])
            let infoHash = RFC9180Suite1.labeledExtract(suite: s, salt: [], label: "info_hash", ikm: info)
            let ksc: [UInt8] = [0] + pskIDHash + infoHash
            let secret = RFC9180Suite1.labeledExtract(suite: s, salt: sharedSecret, label: "secret", ikm: [])
            key = SymmetricKey(data: try RFC9180Suite1.labeledExpand(suite: s, prk: secret, label: "key", info: ksc, length: RFC9180Suite1.nk))
            baseNonce = try RFC9180Suite1.labeledExpand(suite: s, prk: secret, label: "base_nonce", info: ksc, length: RFC9180Suite1.nn)
            exporterSecret = try RFC9180Suite1.labeledExpand(suite: s, prk: secret, label: "exp", info: ksc, length: RFC9180Suite1.nh)
        }
        func nextNonce() throws -> ChaChaPoly.Nonce {
            var n = baseNonce
            for i in 0..<8 { n[n.count - 1 - i] ^= UInt8((seq >> UInt64(8 * i)) & 0xff) }
            seq += 1
            return try ChaChaPoly.Nonce(data: n)
        }
        func seal(aad: [UInt8], plaintext: [UInt8]) throws -> [UInt8] {
            let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nextNonce(), authenticating: aad)
            return Array(box.ciphertext) + Array(box.tag)
        }
        func open(aad: [UInt8], ciphertext: [UInt8]) throws -> [UInt8] {
            guard ciphertext.count >= 16 else { throw WireError.decrypt("ciphertext shorter than the tag") }
            do {
                let box = try ChaChaPoly.SealedBox(nonce: nextNonce(), ciphertext: ciphertext.dropLast(16), tag: ciphertext.suffix(16))
                return Array(try ChaChaPoly.open(box, using: key, authenticating: aad))
            } catch { throw WireError.decrypt("hpke open") }
        }
        func export(context: [UInt8], length: Int) throws -> [UInt8] {
            try RFC9180Suite1.labeledExpand(suite: RFC9180Suite1.hpkeSuite, prk: exporterSecret, label: "sec", info: context, length: length)
        }
    }

    public func newSender(recipientPub: [UInt8], info: [UInt8], ephemeral: [UInt8]) throws -> HPKESender {
        let pkE = try Self.publicKey(sk: ephemeral)
        let dh = try Self.dh(sk: ephemeral, pk: recipientPub)
        let ss = try Self.sharedSecret(dh: dh, kemContext: pkE + recipientPub)
        return try Context(enc: pkE, sharedSecret: ss, info: info)
    }

    public func newRecipient(skR: [UInt8], enc: [UInt8], info: [UInt8]) throws -> HPKERecipient {
        let pkR = try Self.publicKey(sk: skR)
        let dh = try Self.dh(sk: skR, pk: enc)
        let ss = try Self.sharedSecret(dh: dh, kemContext: enc + pkR)
        return try Context(enc: enc, sharedSecret: ss, info: info)
    }
}

/// Differential check against CryptoKit's own HPKE (spike S1.4: it has the exporter, but no injectable ephemeral key).
public enum HPKECryptoKitCheck {
    static var suite: HPKE.Ciphersuite { HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly) }

    /// Our sender -> CryptoKit recipient: the ciphertext opens and the exporter agrees.
    public static func ourSenderToCryptoKit(skR: [UInt8], info: [UInt8], ephemeral: [UInt8], aad: [UInt8], plaintext: [UInt8], exportContext: [UInt8]) throws -> Bool {
        let pkR = try RFC9180Suite1.publicKey(sk: skR)
        let ours = try RFC9180Suite1().newSender(recipientPub: pkR, info: info, ephemeral: ephemeral)
        let ct = try ours.seal(aad: aad, plaintext: plaintext)
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: skR)
        var theirs = try HPKE.Recipient(privateKey: key, ciphersuite: suite, info: Data(info), encapsulatedKey: Data(ours.enc))
        let pt = try theirs.open(Data(ct), authenticating: Data(aad))
        let ex = try theirs.exportSecret(context: Data(exportContext), outputByteCount: 32).withUnsafeBytes { Array($0) }
        let ourEx = try ours.export(context: exportContext, length: 32)
        return Array(pt) == plaintext && ex == ourEx
    }

    /// CryptoKit sender -> our recipient.
    public static func cryptoKitSenderToOurs(skR: [UInt8], info: [UInt8], aad: [UInt8], plaintext: [UInt8], exportContext: [UInt8]) throws -> Bool {
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: skR)
        var theirs = try HPKE.Sender(recipientKey: key.publicKey, ciphersuite: suite, info: Data(info))
        let ct = try theirs.seal(Data(plaintext), authenticating: Data(aad))
        let ours = try RFC9180Suite1().newRecipient(skR: skR, enc: Array(theirs.encapsulatedKey), info: info)
        let pt = try ours.open(aad: aad, ciphertext: Array(ct))
        let ex = try theirs.exportSecret(context: Data(exportContext), outputByteCount: 32).withUnsafeBytes { Array($0) }
        let ourEx = try ours.export(context: exportContext, length: 32)
        return pt == plaintext && ex == ourEx
    }
}
