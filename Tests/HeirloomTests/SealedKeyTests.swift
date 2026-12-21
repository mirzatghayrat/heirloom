import CryptoKit
import Foundation
import Security
import Testing
@testable import Heirloom

private struct Mini {
    let secret: SecKey, text: String
    init() throws {
        secret = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 3072] as CFDictionary, nil))
        let open = try #require(SecKeyCopyPublicKey(secret))
        text = (try #require(SecKeyCopyExternalRepresentation(open, nil)) as Data).base64EncodedString()
    }
    func answer(_ nonce: String, token: String) throws -> JSON {
        let code = HMAC<SHA256>.authenticationCode(for: Data("heirloom-key-v1\n\(nonce)\n\(text)".utf8), using: SymmetricKey(data: Data(token.utf8)))
        let proof = code.map { String(format: "%02x", $0) }.joined()
        return try JSON.parse(JSONSerialization.data(withJSONObject: ["public_key": text, "id": "1", "proof": proof]))
    }
}

@Test func onlyTheMacMiniCanOpenTheKey() throws {
    let mini = try Mini(), nonce = SealedKey.nonce()
    let sealed = try SealedKey.seal("made-up-key", with: SealedKey.lock(mini.answer(nonce, token: "t"), nonce: nonce, token: "t"))
    #expect(!sealed.contains("made-up-key"))
    let opened = SecKeyCreateDecryptedData(mini.secret, .rsaEncryptionOAEPSHA256, try #require(Data(base64Encoded: sealed)) as CFData, nil)
    #expect((opened as Data?).map { String(decoding: $0, as: UTF8.self) } == "made-up-key")
}

@Test func somebodyWhoDoesNotKnowThePairingCodeGetsNothing() throws {
    let mini = try Mini(), nonce = SealedKey.nonce()
    #expect(throws: SealedKey.Failure.self) { try SealedKey.lock(mini.answer(nonce, token: "guess"), nonce: nonce, token: "t") }
    // An answer to an earlier question does not count either.
    #expect(throws: SealedKey.Failure.self) { try SealedKey.lock(mini.answer("old", token: "t"), nonce: nonce, token: "t") }
    #expect(throws: SealedKey.Failure.self) { try SealedKey.lock(.null, nonce: nonce, token: "t") }
}

@Test func somethingFarTooLongIsNotAKey() throws {
    let mini = try Mini(), nonce = SealedKey.nonce()
    let lock = try SealedKey.lock(mini.answer(nonce, token: "t"), nonce: nonce, token: "t")
    #expect(throws: SealedKey.Failure.self) { try SealedKey.seal(String(repeating: "x", count: 400), with: lock) }
    #expect(nonce.count == 64 && nonce != SealedKey.nonce())
}

/// An answer made by the Mac mini's own code, with a made-up code and a key thrown away since.
@Test func theMacMinisRealAnswerIsUnderstood() throws {
    let nonce = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
    let answer = try JSON.parse(Data(#"{"public_key":"MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAy85vqh3VFzcRZIQYK4wM3ow5bXdT0V0iGkdChzn91MTsvLjqeWkAHjjjgDjIuDqipabZlfN7xSvu2o2kjGRQDB07ZSXgX1ggSCC7yJ7/557UWOXLXBUCkFSzefGY5J97c1NaEG8Ngeau2/AyU1y/aBAlD34ocmbNEYQVDeP5f+AkiHr1kuQfZjxlU9zXaXyZKnaL2eO+CVSZilNEbKmwzRr/2UjbtqmDean8E934DqcnZRtSFVh9JB4QR+XRa4VvT0t4mmp7qIvoRKegzocieu4+gCMtDBJdNd+ivJNEmO11pzx5IlNIY4GiP9olCBXs9WR20Zp6ASrSZswAj5OuoWG8skCX17HUV1/Elt8JAKNVfJxgpE0Vehaoqw6p7qsiaVy0BOBVdtPuP1kqLb+3m30qpBX9F19BgI0oVDNieX4S6RgzDHknenkZu5cveRraHSCss6pQzc4sJOn5xTRKwGugQDtcGDplVxSQBe6Iww+WE6RhYdglCXAzVhLoIpNpAgMBAAE=","id":"26dec860e952f953","proof":"8f8de0200fb0ddd773b7599028820ab23a055ede4d81aed53ca56ffa6e07e1b2"}"#.utf8))
    let lock = try SealedKey.lock(answer, nonce: nonce, token: "test-token")
    #expect(Data(base64Encoded: try SealedKey.seal("made-up", with: lock))?.count == 384)
    #expect(throws: SealedKey.Failure.self) { try SealedKey.lock(answer, nonce: nonce, token: "other-token") }
}
