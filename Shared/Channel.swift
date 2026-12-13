import CryptoKit
import Foundation

// Both sides commit before revealing their ephemeral key. In particular a party
// with a copied QR cannot pick its key after learning the other side's key.
struct Handshake {
    private let key = Curve25519.KeyAgreement.PrivateKey()
    var reveal: Data { key.publicKey.rawRepresentation }
    var commitment: Data { Data(SHA256.hash(data: reveal)) }

    func complete(commitment: Data, reveal peer: Data, binding: Data, host: Bool) throws -> Channel {
        guard binding.count == 32, peer != reveal, Data(SHA256.hash(data: peer)) == commitment
        else { throw TiltError.malformed }
        let other = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let shared = try key.sharedSecretFromKeyAgreement(with: other)
        let transcript = binding + (host ? reveal + peer : peer + reveal)
        let root = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript,
            sharedInfo: Data("Tilt v2 channel".utf8), outputByteCount: 32)
        return Channel(root: root, host: host)
    }
}

final class Channel {
    private let root: SymmetricKey
    private let inbound: SymmetricKey
    private let outbound: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    static let overhead = 16

    private static func derive(_ root: SymmetricKey, _ label: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: root, info: Data(label.utf8), outputByteCount: 32)
    }
    init(root: SymmetricKey, host: Bool) {
        self.root = root
        inbound = Self.derive(root, host ? "duo to mac" : "mac to duo")
        outbound = Self.derive(root, host ? "mac to duo" : "duo to mac")
    }
    func code(_ id: UUID) -> String {
        let value = Self.derive(root, "compare " + id.uuidString).withUnsafeBytes {
            $0.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        return String(format: "%06d", Int(value % 1_000_000))
    }
    func pairingKey(_ id: UUID) -> Data {
        Self.derive(root, "pair " + id.uuidString).withUnsafeBytes { Data($0) }
    }
    // Ordered TCP stream. A fresh key per direction per handshake, with an
    // implicit record number. Failure is terminal, never resynchronise.
    private func nonce(_ count: UInt64) throws -> AES.GCM.Nonce {
        guard count < .max else { throw TiltError.malformed }
        var bytes = Data(count: 4)
        bytes.appendBE(count)
        return try AES.GCM.Nonce(data: bytes)
    }
    func seal(_ frame: Data) throws -> Data {
        let box = try AES.GCM.seal(frame.dropFirst(4), using: outbound, nonce: nonce(sent))
        sent += 1
        var result = Data()
        result.appendBE(UInt32(box.ciphertext.count + box.tag.count))
        result.append(box.ciphertext)
        result.append(box.tag)
        return result
    }
    func open(_ bytes: Data) throws -> Data {
        guard bytes.count > Self.overhead else { throw TiltError.malformed }
        let box = try AES.GCM.SealedBox(nonce: nonce(received), ciphertext: bytes.dropLast(Self.overhead),
                                        tag: bytes.suffix(Self.overhead))
        let clear = try AES.GCM.open(box, using: inbound)
        received += 1
        return clear
    }
}
