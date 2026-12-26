import Testing
@testable import HeaterProtocol

/// Reference vectors from docs/protocol.md §2 (PIN 1234).
@Test(arguments: [
    (Command.requestStatus, [0xAA, 0x55, 0x0C, 0x22, 0x01, 0x00, 0x00, 0x2F] as [UInt8]),
    (.setPower(true), [0xAA, 0x55, 0x0C, 0x22, 0x03, 0x01, 0x00, 0x32]),
    (.setPower(false), [0xAA, 0x55, 0x0C, 0x22, 0x03, 0x00, 0x00, 0x31]),
    (.setMode(.level), [0xAA, 0x55, 0x0C, 0x22, 0x02, 0x01, 0x00, 0x31]),
    (.setMode(.thermostat), [0xAA, 0x55, 0x0C, 0x22, 0x02, 0x02, 0x00, 0x32]),
    (.setTarget(25), [0xAA, 0x55, 0x0C, 0x22, 0x04, 0x19, 0x00, 0x4B]),
])
func commandMatchesReferenceVector(command: Command, expected: [UInt8]) {
    #expect(command.frame(pin: .factoryDefault) == expected)
    let parsed = Command.parse(expected)
    #expect(parsed?.command == command)
    #expect(parsed?.pin == .factoryDefault)
}

@Test func pinIsSplitIntoHundredsAndRemainder() {
    let frame = Command.requestStatus.frame(pin: PIN(907)!)
    #expect(frame[2] == 9)
    #expect(frame[3] == 7)
}

@Test func pinRejectsOutOfRangeValues() {
    #expect(PIN(-1) == nil)
    #expect(PIN(10000) == nil)
    #expect(PIN(0) != nil)
    #expect(PIN(9999) != nil)
}

@Test func parseRejectsMalformedFrames() {
    let good = Command.setPower(true).frame(pin: .factoryDefault)
    #expect(Command.parse(Array(good.dropLast())) == nil)

    var badChecksum = good
    badChecksum[7] &+= 1
    #expect(Command.parse(badChecksum) == nil)

    var badHeader = good
    badHeader[1] = 0x66
    #expect(Command.parse(badHeader) == nil)
}

@Test func obfuscationIsItsOwnInverse() {
    let bytes = (0..<48).map { UInt8($0 * 5 % 256) }
    #expect(Obfuscation.apply(bytes) != bytes)
    #expect(Obfuscation.apply(Obfuscation.apply(bytes)) == bytes)
}

@Test func obfuscationUsesRepeatingPasswordKey() {
    let zeros = [UInt8](repeating: 0, count: 10)
    #expect(Obfuscation.apply(zeros) == Array("passwordpa".utf8))
}
