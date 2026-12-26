import Testing
@testable import HeaterProtocol

private let codec = DraftPlainAA55Codec()

private func frame(_ bytes: [UInt8]) -> RawFrame {
    RawFrame(family: .aa55, wasEncoded: false, bytes: bytes)
}

@Test func decodesFieldsAtDraftSpecOffsets() throws {
    // Hand-built from the table in docs/protocol.md §4, not from the encoder.
    var b = [UInt8](repeating: 0, count: 18)
    b[0] = 0xAA; b[1] = 0x55
    b[2] = 1            // command echo
    b[3] = 1            // on
    b[4] = 0            // no error
    b[5] = 3            // running
    b[6] = 0x2C; b[7] = 0x01   // altitude 300 m
    b[8] = 2            // thermostat
    b[9] = 22           // target 22 °C
    b[10] = 4           // level 5
    b[11] = 0x7E; b[12] = 0x00 // 12.6 V
    b[13] = 0xB4; b[14] = 0x00 // case 180 °C
    b[15] = 0xFB; b[16] = 0xFF // cabin −5 °C

    let status = try codec.decode(frame(b))
    #expect(status.isOn)
    #expect(status.step == .running)
    #expect(status.mode == .thermostat)
    #expect(status.targetTemperature == 22)
    #expect(status.level == 5)
    #expect(status.altitude == 300)
    #expect(status.supplyVoltage == 12.6)
    #expect(status.caseTemperature == 180)
    #expect(status.cabinTemperature == -5)
    #expect(status.errorCode == 0)
}

@Test func levelModeReadsLevelFromTargetByte() throws {
    let status = HeaterStatus(isOn: true, step: .running, mode: .level, level: 7)
    let decoded = try codec.decode(frame(codec.encode(status, echoing: 1)))
    #expect(decoded.level == 7)
    #expect(decoded.targetTemperature == nil)
}

@Test func encodeThenDecodeRoundTrips() throws {
    let statuses = [
        HeaterStatus(),
        HeaterStatus(isOn: true, step: .ignition, mode: .thermostat, level: 4,
                     targetTemperature: 21, supplyVoltage: 13.8, caseTemperature: 95,
                     cabinTemperature: -12, altitude: 1850, errorCode: 0),
        HeaterStatus(isOn: false, step: .cooldown, mode: .level, level: 10,
                     supplyVoltage: 10.9, caseTemperature: 140, cabinTemperature: 24,
                     altitude: 0, errorCode: 6),
    ]
    for status in statuses {
        #expect(try codec.decode(frame(codec.encode(status, echoing: 1))) == status)
    }
}

@Test func unknownStepAndModeValuesArePreserved() throws {
    var b = codec.encode(HeaterStatus(), echoing: 1)
    b[5] = 9
    b[8] = 7
    let status = try codec.decode(frame(b))
    #expect(status.step == .unknown(9))
    #expect(status.mode == .unknown(7))
}

@Test func rejectsOtherLayouts() {
    let bytes = codec.encode(HeaterStatus(), echoing: 1)
    #expect(throws: StatusDecodingError.unsupportedLayout) {
        try codec.decode(RawFrame(family: .aa66, wasEncoded: false, bytes: bytes))
    }
    #expect(throws: StatusDecodingError.unsupportedLayout) {
        try codec.decode(RawFrame(family: .aa55, wasEncoded: true, bytes: bytes))
    }
    #expect(throws: StatusDecodingError.wrongLength(10)) {
        try codec.decode(frame(Array(bytes.prefix(10))))
    }
}
