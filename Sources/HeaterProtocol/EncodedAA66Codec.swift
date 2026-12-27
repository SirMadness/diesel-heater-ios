/// Codec for the XOR-encoded 48-byte `AA 66` layout (variant D in
/// docs/protocol.md §5). This is what the owner's Vevor S5D225A sends,
/// confirmed by one captured reply on 2026-12-26 (docs/protocol.md §8).
///
/// Confirmed by that reply and the owner's readings: the header, length and
/// encoding; the running state, step, mode, level and target offsets; that
/// the target is in °F when byte 27 is 1; altitude in tenths of a metre;
/// cabin temperature in tenths of °C. Still taken from the draft spec and
/// not checked: the unit of case temperature and the error code position. The frame carries no checksum that we can find.
public struct EncodedAA66Codec: StatusCodec {
    public static let length = FrameAssembler.encodedLength

    public init() {}

    public func decode(_ frame: RawFrame) throws(StatusDecodingError) -> HeaterStatus {
        guard frame.family == .aa66, frame.wasEncoded else { throw .unsupportedLayout }
        let b = frame.bytes
        guard b.count == Self.length else { throw .wrongLength(b.count) }

        let mode = RunningMode(rawValue: b[8])
        return HeaterStatus(
            isOn: b[3] == 1,
            step: RunningStep(rawValue: b[5]),
            mode: mode,
            level: Int(b[10]),
            targetTemperature: mode == .thermostat ? Int(b[9]) : nil,
            targetUnit: b[27] == 1 ? .fahrenheit : .celsius,
            supplyVoltage: Double(Self.u16be(b, 11)) / 10,
            caseTemperature: Int(Int16(bitPattern: Self.u16be(b, 13))),
            cabinTemperature: Double(Int16(bitPattern: Self.u16be(b, 32))) / 10,
            altitude: Int((Double(Self.u16be(b, 6)) / 10).rounded()),
            errorCode: Int(b[35] & 0x3F)
        )
    }

    /// Returns the frame as it travels over Bluetooth, XOR-encoded.
    public func encode(_ status: HeaterStatus, echoing command: UInt8) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: Self.length)
        b[0] = 0xAA
        b[1] = 0x66
        b[2] = command
        b[3] = status.isOn ? 1 : 0
        b[5] = status.step.rawValue
        Self.put(UInt16(clamping: status.altitude * 10), in: &b, at: 6)
        b[8] = status.mode.rawValue
        b[9] = UInt8(clamping: status.targetTemperature ?? 0)
        b[10] = UInt8(clamping: status.level)
        Self.put(UInt16(clamping: Int((status.supplyVoltage * 10).rounded())), in: &b, at: 11)
        Self.put(UInt16(bitPattern: Int16(clamping: status.caseTemperature)), in: &b, at: 13)
        b[27] = status.targetUnit == .fahrenheit ? 1 : 0
        Self.put(UInt16(bitPattern: Int16(clamping: Int((status.cabinTemperature * 10).rounded()))), in: &b, at: 32)
        b[35] = UInt8(clamping: status.errorCode) & 0x3F
        return Obfuscation.apply(b)
    }

    private static func u16be(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func put(_ value: UInt16, in bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8(value >> 8)
        bytes[offset + 1] = UInt8(value & 0xFF)
    }
}

/// Decodes whichever supported layout arrives. Encodes (for the simulated
/// heater) in the layout the real heater uses.
public struct AutoStatusCodec: StatusCodec {
    public init() {}

    public func decode(_ frame: RawFrame) throws(StatusDecodingError) -> HeaterStatus {
        switch (frame.family, frame.wasEncoded) {
        case (.aa66, true): try EncodedAA66Codec().decode(frame)
        case (.aa55, false): try DraftPlainAA55Codec().decode(frame)
        default: throw .unsupportedLayout
        }
    }

    public func encode(_ status: HeaterStatus, echoing command: UInt8) -> [UInt8] {
        EncodedAA66Codec().encode(status, echoing: command)
    }
}
