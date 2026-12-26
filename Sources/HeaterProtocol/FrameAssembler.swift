/// One complete status frame, XOR-decoded if it arrived encoded.
public struct RawFrame: Sendable, Equatable {
    public enum Family: Sendable, Equatable {
        case aa55
        case aa66
    }

    public let family: Family
    /// True if the frame arrived XOR-encoded (the 48-byte layouts).
    public let wasEncoded: Bool
    /// Frame bytes after decoding; always starts with the plain header.
    public let bytes: [UInt8]

    public init(family: Family, wasEncoded: Bool, bytes: [UInt8]) {
        self.family = family
        self.wasEncoded = wasEncoded
        self.bytes = bytes
    }
}

/// Turns BLE notifications into complete status frames.
///
/// A plain frame (18–20 bytes) always fits in one notification, even at the
/// smallest BLE packet size. A 48-byte encoded frame may arrive split across
/// several notifications, so those are buffered until 48 bytes are in hand.
///
/// The framing rules are inferred from the draft spec and are not yet
/// confirmed by a capture (docs/protocol.md §3).
public struct FrameAssembler: Sendable {
    public static let plainLengths = 18...20
    public static let encodedLength = 48

    private var buffer: [UInt8] = []
    /// Bytes thrown away because they did not form a frame.
    public private(set) var discardedByteCount = 0

    public init() {}

    /// Drops any partial frame. Call before sending a new request so a stale
    /// fragment cannot be glued onto the next reply.
    public mutating func reset() {
        discardedByteCount += buffer.count
        buffer.removeAll()
    }

    /// Feeds one notification. Returns a frame when one is complete.
    public mutating func append(_ chunk: [UInt8]) -> RawFrame? {
        if buffer.isEmpty {
            guard Self.header(of: chunk) != nil else {
                discardedByteCount += chunk.count
                return nil
            }
            buffer = chunk
        } else {
            buffer += chunk
        }

        switch evaluate() {
        case .complete(let frame):
            return frame
        case .incomplete:
            return nil
        case .overflow:
            // The buffered start was never completed. Drop it, and treat this
            // notification as the possible start of a new frame.
            discardedByteCount += buffer.count - chunk.count
            buffer.removeAll()
            guard Self.header(of: chunk) != nil else {
                discardedByteCount += chunk.count
                return nil
            }
            buffer = chunk
            if case .complete(let frame) = evaluate() { return frame }
            if case .overflow = evaluate() {
                discardedByteCount += buffer.count
                buffer.removeAll()
            }
            return nil
        }
    }

    private enum Evaluation {
        case complete(RawFrame)
        case incomplete
        case overflow
    }

    private mutating func evaluate() -> Evaluation {
        guard let header = Self.header(of: buffer) else { return .overflow }
        if header.encoded {
            if buffer.count < Self.encodedLength { return .incomplete }
            if buffer.count > Self.encodedLength { return .overflow }
            let frame = RawFrame(family: header.family, wasEncoded: true,
                                 bytes: Obfuscation.apply(buffer))
            buffer.removeAll()
            return .complete(frame)
        } else {
            if buffer.count < Self.plainLengths.lowerBound { return .incomplete }
            if buffer.count > Self.plainLengths.upperBound { return .overflow }
            let frame = RawFrame(family: header.family, wasEncoded: false, bytes: buffer)
            buffer.removeAll()
            return .complete(frame)
        }
    }

    private static func header(of bytes: [UInt8]) -> (family: RawFrame.Family, encoded: Bool)? {
        guard bytes.count >= 2 else { return nil }
        if let family = family(bytes[0], bytes[1]) {
            return (family, false)
        }
        if let family = family(bytes[0] ^ Obfuscation.key[0], bytes[1] ^ Obfuscation.key[1]) {
            return (family, true)
        }
        return nil
    }

    private static func family(_ first: UInt8, _ second: UInt8) -> RawFrame.Family? {
        switch (first, second) {
        case (0xAA, 0x55): .aa55
        case (0xAA, 0x66): .aa66
        default: nil
        }
    }
}
