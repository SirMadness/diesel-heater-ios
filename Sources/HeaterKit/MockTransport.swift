import HeaterProtocol

/// A transport backed by a `SimulatedHeater`, for UI work and tests without
/// hardware. The properties below script the failures a real link can have.
@MainActor
public final class MockTransport: HeaterTransport {
    public var onEvent: (@MainActor (TransportEvent) -> Void)?

    public var heater: SimulatedHeater
    public let codec: any StatusCodec

    /// How long `connect()` takes and how long a reply takes to arrive.
    public var connectDelay: Duration = .zero
    public var replyDelay: Duration = .zero
    /// The next this-many `connect()` calls fail.
    public var connectFailuresRemaining = 0
    /// When set, every `connect()` fails with this error.
    public var connectError: TransportError?
    /// The next this-many commands are received but never answered.
    public var repliesToDrop = 0
    /// When set, each reply is delivered in notifications of at most this size.
    public var maxNotificationLength: Int?

    public private(set) var isConnected = false
    public private(set) var connectCount = 0
    public private(set) var sentFrames: [[UInt8]] = []

    public init(heater: SimulatedHeater = SimulatedHeater(),
                codec: any StatusCodec = DraftPlainAA55Codec()) {
        self.heater = heater
        self.codec = codec
    }

    public func connect() async throws(TransportError) {
        connectCount += 1
        if connectDelay > .zero { try? await Task.sleep(for: connectDelay) }
        if let connectError { throw connectError }
        if connectFailuresRemaining > 0 {
            connectFailuresRemaining -= 1
            throw .heaterNotFound
        }
        isConnected = true
    }

    public func disconnect() {
        isConnected = false
    }

    public func send(_ bytes: [UInt8]) throws(TransportError) {
        guard isConnected else { throw .notConnected }
        sentFrames.append(bytes)
        if repliesToDrop > 0 {
            repliesToDrop -= 1
            return
        }
        guard let reply = heater.handle(commandFrame: bytes, codec: codec) else { return }
        let delay = replyDelay
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            self?.deliver(reply)
        }
    }

    /// Simulates the link dropping, as when the phone goes out of range.
    public func dropLink() {
        guard isConnected else { return }
        isConnected = false
        onEvent?(.disconnected)
    }

    private func deliver(_ reply: [UInt8]) {
        guard isConnected else { return }
        guard let size = maxNotificationLength, size > 0 else {
            onEvent?(.received(reply))
            return
        }
        var start = 0
        while start < reply.count {
            let end = min(start + size, reply.count)
            onEvent?(.received(Array(reply[start..<end])))
            start = end
        }
    }
}
