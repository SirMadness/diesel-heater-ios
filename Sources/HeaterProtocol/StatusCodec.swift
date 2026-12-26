public enum StatusDecodingError: Error, Equatable, Sendable {
    /// The frame is a layout this codec does not handle.
    case unsupportedLayout
    case wrongLength(Int)
}

/// Converts between status frames and `HeaterStatus`.
///
/// `encode` exists so the simulated heater and the tests can produce frames;
/// the app itself only decodes.
public protocol StatusCodec: Sendable {
    func decode(_ frame: RawFrame) throws(StatusDecodingError) -> HeaterStatus
    func encode(_ status: HeaterStatus, echoing command: UInt8) -> [UInt8]
}

/// PROVISIONAL codec for the plain `AA 55` layout (variant A in
/// docs/protocol.md §4), written from the draft spec before any capture.
///
/// It exists so the simulated heater, the store and the UI have a byte format
/// to exchange. Once a capture shows which layout the real heater sends, this
/// is corrected or replaced. Known gaps:
/// - the checksum is written but not verified, because its span is unconfirmed
/// - 18 bytes is assumed; the spec allows 18–20 without saying what is added
public struct DraftPlainAA55Codec: StatusCodec {
    public static let length = 18

    public init() {}

    public func decode(_ frame: RawFrame) throws(StatusDecodingError) -> HeaterStatus {
        guard frame.family == .aa55, !frame.wasEncoded else { throw .unsupportedLayout }
        let b = frame.bytes
        guard FrameAssembler.plainLengths.contains(b.count) else { throw .wrongLength(b.count) }

        let mode = RunningMode(rawValue: b[8])
        return HeaterStatus(
            isOn: b[3] == 1,
            step: RunningStep(rawValue: b[5]),
            mode: mode,
            level: mode == .level ? Int(b[9]) : Int(b[10]) + 1,
            targetTemperature: mode == .thermostat ? Int(b[9]) : nil,
            supplyVoltage: Double(Self.u16le(b, 11)) / 10,
            caseTemperature: Int(Int16(bitPattern: Self.u16le(b, 13))),
            cabinTemperature: Double(Int16(bitPattern: Self.u16le(b, 15))),
            altitude: Int(Self.u16le(b, 6)),
            errorCode: Int(b[4])
        )
    }

    public func encode(_ status: HeaterStatus, echoing command: UInt8) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: Self.length)
        b[0] = 0xAA
        b[1] = 0x55
        b[2] = command
        b[3] = status.isOn ? 1 : 0
        b[4] = UInt8(clamping: status.errorCode)
        b[5] = status.step.rawValue
        Self.put(UInt16(clamping: status.altitude), in: &b, at: 6)
        b[8] = status.mode.rawValue
        b[9] = status.mode == .thermostat
            ? UInt8(clamping: status.targetTemperature ?? 0)
            : UInt8(clamping: status.level)
        b[10] = UInt8(clamping: status.level - 1)
        Self.put(UInt16(clamping: Int((status.supplyVoltage * 10).rounded())), in: &b, at: 11)
        Self.put(UInt16(bitPattern: Int16(clamping: status.caseTemperature)), in: &b, at: 13)
        Self.put(UInt16(bitPattern: Int16(clamping: Int(status.cabinTemperature.rounded()))), in: &b, at: 15)
        b[17] = Checksum.sum8(b[2..<17])
        return b
    }

    private static func u16le(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func put(_ value: UInt16, in bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8(value >> 8)
    }
}
