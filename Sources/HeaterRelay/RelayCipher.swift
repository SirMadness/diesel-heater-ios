import CryptoKit
import Foundation

/// Encrypts and authenticates what the two phones exchange, so the relay (or
/// anyone who gets into it) can neither read heater data nor forge a command.
///
/// Each message is sealed with ChaCha20-Poly1305 under the pairing key. The
/// message kind is bound in as well, so a status blob cannot be passed off as
/// a command or the other way round.
struct RelayCipher: Sendable {
    enum Kind: String, Sendable {
        case status
        case command
    }

    enum Failure: Error {
        case notBase64
    }

    private let key: SymmetricKey

    init(key: Data) {
        self.key = SymmetricKey(data: key)
    }

    func seal(_ value: some Encodable, as kind: Kind) throws -> String {
        let plain = try JSONEncoder().encode(value)
        let box = try ChaChaPoly.seal(plain, using: key, authenticating: Data(kind.rawValue.utf8))
        return box.combined.base64EncodedString()
    }

    func open<Value: Decodable>(_ type: Value.Type, from blob: String, as kind: Kind) throws -> Value {
        guard let combined = Data(base64Encoded: blob) else { throw Failure.notBase64 }
        let box = try ChaChaPoly.SealedBox(combined: combined)
        let plain = try ChaChaPoly.open(box, using: key, authenticating: Data(kind.rawValue.utf8))
        return try JSONDecoder().decode(type, from: plain)
    }
}
