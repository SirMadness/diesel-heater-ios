import CryptoKit
import Foundation

/// Everything two phones need to reach each other through a relay: where the
/// relay is, the relay's access token, which channel to use, and the key that
/// encrypts what they exchange. The relay never sees the key.
public struct RelayPairing: Codable, Equatable, Sendable {
    public var server: URL
    public var token: String
    /// 32 lowercase hex characters.
    public var channel: String
    /// 32 random bytes.
    public var key: Data

    public init(server: URL, token: String, channel: String, key: Data) {
        self.server = server
        self.token = token
        self.channel = channel
        self.key = key
    }

    public enum InputError: Error, Equatable, Sendable {
        case badServerAddress
        /// Plain http is only accepted for local addresses.
        case needsHTTPS
        case missingToken
        case badLink
    }

    /// Makes a new pairing with a fresh channel and key.
    public static func generate(server text: String, token: String) throws(InputError) -> RelayPairing {
        let server = try serverURL(from: text)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw .missingToken }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let channel = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        return RelayPairing(server: server, token: token, channel: channel, key: key)
    }

    static func serverURL(from text: String) throws(InputError) -> URL {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              let host = url.host(), !host.isEmpty, url.query == nil, url.fragment == nil
        else { throw .badServerAddress }
        switch scheme {
        case "https":
            return url
        case "http":
            guard isLocal(host) else { throw .needsHTTPS }
            return url
        default:
            throw .badServerAddress
        }
    }

    /// Hosts iOS lets an app reach over plain http: names without a dot,
    /// `.local` names and literal IP addresses.
    private static func isLocal(_ host: String) -> Bool {
        if !host.contains(".") || host.hasSuffix(".local") { return true }
        if host.contains(":") { return true }  // IPv6 literal
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    // MARK: - Link

    private static let linkPrefix = "heater-relay:v1:"

    /// A single line of text carrying the whole pairing, for moving it to the
    /// other phone. Anyone holding it can monitor and stop the heater, so it
    /// should be shared directly (AirDrop, or copy and paste), not posted.
    public var link: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        let text = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Self.linkPrefix + text
    }

    public init(link: String) throws(InputError) {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.linkPrefix) else { throw .badLink }
        var text = String(trimmed.dropFirst(Self.linkPrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text.append("=") }
        guard let data = Data(base64Encoded: text),
              let pairing = try? JSONDecoder().decode(RelayPairing.self, from: data),
              pairing.key.count == 32,
              pairing.channel.count == 32,
              pairing.channel.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              !pairing.token.isEmpty,
              (try? Self.serverURL(from: pairing.server.absoluteString)) != nil
        else { throw .badLink }
        self = pairing
    }
}
