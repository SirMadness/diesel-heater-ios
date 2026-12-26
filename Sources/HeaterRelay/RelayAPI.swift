import Foundation

public enum RelayError: Error, Equatable, Sendable {
    /// The relay refused the access token.
    case badToken
    case http(Int)
    case unreachable(String)
    case badResponse

    public var message: String {
        switch self {
        case .badToken: "The relay refused the access token."
        case .http(let code): "The relay answered with error \(code)."
        case .unreachable(let reason): "The relay could not be reached. \(reason)"
        case .badResponse: "The relay sent an answer that could not be understood."
        }
    }
}

public struct RelayStatus: Equatable, Sendable {
    public let version: Int64
    public let blob: String
}

public struct RelayQueuedCommand: Equatable, Sendable {
    public let id: Int64
    public let blob: String
}

/// The relay's four operations. Blobs are opaque to the relay.
public protocol RelayAPI: Sendable {
    func putStatus(_ blob: String) async throws(RelayError)
    /// Waits up to `wait` seconds for a status newer than `after`; nil if none came.
    func getStatus(after: Int64, wait: Int) async throws(RelayError) -> RelayStatus?
    func postCommand(_ blob: String) async throws(RelayError)
    /// Waits up to `wait` seconds for commands newer than `after`.
    func getCommands(after: Int64, wait: Int) async throws(RelayError) -> [RelayQueuedCommand]
}

/// Talks to `relay/relay.py` over HTTP(S).
public struct HTTPRelayAPI: RelayAPI {
    private let base: URL
    private let token: String
    private let session: URLSession

    public init(pairing: RelayPairing) {
        base = pairing.server.appending(path: "v1").appending(path: pairing.channel)
        token = pairing.token
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    public func putStatus(_ blob: String) async throws(RelayError) {
        _ = try await send("PUT", "status", body: blob)
    }

    public func getStatus(after: Int64, wait: Int) async throws(RelayError) -> RelayStatus? {
        guard let data = try await send("GET", "status", after: after, wait: wait) else { return nil }
        struct Reply: Decodable { let version: Int64; let blob: String }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw .badResponse }
        return RelayStatus(version: reply.version, blob: reply.blob)
    }

    public func postCommand(_ blob: String) async throws(RelayError) {
        _ = try await send("POST", "commands", body: blob)
    }

    public func getCommands(after: Int64, wait: Int) async throws(RelayError) -> [RelayQueuedCommand] {
        guard let data = try await send("GET", "commands", after: after, wait: wait) else { return [] }
        struct Reply: Decodable {
            struct Item: Decodable { let id: Int64; let blob: String }
            let commands: [Item]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw .badResponse }
        return reply.commands.map { RelayQueuedCommand(id: $0.id, blob: $0.blob) }
    }

    /// Returns the body, or nil for "204 No Content".
    private func send(_ method: String, _ resource: String, body: String? = nil,
                      after: Int64? = nil, wait: Int = 0) async throws(RelayError) -> Data? {
        var url = base.appending(path: resource)
        if let after {
            url.append(queryItems: [URLQueryItem(name: "after", value: String(after)),
                                    URLQueryItem(name: "wait", value: String(wait))])
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = TimeInterval(wait + 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = body.map { Data($0.utf8) }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw .badResponse }
        switch http.statusCode {
        case 200: return data
        case 204: return nil
        case 401: throw .badToken
        default: throw .http(http.statusCode)
        }
    }
}
