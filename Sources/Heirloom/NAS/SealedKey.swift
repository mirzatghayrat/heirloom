import CryptoKit
import Foundation
import Security

/// Locks a secret so that only the Mac mini can open it; then it can take any way there.
nonisolated enum SealedKey {
    enum Failure: Error { case notTheMacMini, tooLong }

    /// The Mac mini's public key, once the answer proves that it comes from a service which
    /// knows the pairing code. `nonce` keeps an old answer from being used again.
    static func lock(_ answer: JSON, nonce: String, token: String) throws -> SecKey {
        guard let text = answer["public_key"].string, let der = Data(base64Encoded: text),
              let proof = answer["proof"].string.flatMap(bytes),
              HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: Data("heirloom-key-v1\n\(nonce)\n\(text)".utf8),
                                                     using: SymmetricKey(data: Data(token.utf8))),
              let key = SecKeyCreateWithData(der as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                                             kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil),
              SecKeyGetBlockSize(key) >= 256 else { throw Failure.notTheMacMini }
        return key
    }

    static func seal(_ secret: String, with key: SecKey) throws -> String {
        guard let sealed = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA256, Data(secret.utf8) as CFData, nil) else { throw Failure.tooLong }
        return (sealed as Data).base64EncodedString()
    }

    static func nonce() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } }

    private static func bytes(_ hex: String) -> Data? {
        guard hex.utf8.count == 64 else { return nil }
        var out = Data(), rest = Substring(hex)
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            out.append(byte); rest = rest.dropFirst(2)
        }
        return out
    }
}

extension HeirloomClient {
    /// Hands the butler's API key to the Mac mini, locked, and tells how the first try went.
    func saveButlerKey(_ key: String, provider: String) async throws -> JSON {
        let nonce = SealedKey.nonce()
        let answer = try await json("/api/v1/butler/key?nonce=\(nonce)")
        let lock = try SealedKey.lock(answer, nonce: nonce, token: pairing.token)
        return try await post("/api/v1/butler/key", ["provider": provider, "id": answer["id"].string ?? "",
                                                     "sealed": try SealedKey.seal(key, with: lock)])
    }
}
