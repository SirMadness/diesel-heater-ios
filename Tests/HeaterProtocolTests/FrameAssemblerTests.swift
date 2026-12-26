import Testing
@testable import HeaterProtocol

private func plainFrame(header second: UInt8 = 0x55, length: Int = 18) -> [UInt8] {
    [0xAA, second] + (2..<length).map { UInt8($0) }
}

/// A 48-byte frame as it would arrive on the air: plain content, XOR-encoded.
private func encodedFrame(header second: UInt8 = 0x55) -> (plain: [UInt8], wire: [UInt8]) {
    let plain = [0xAA, second] + (2..<48).map { UInt8($0 &* 3) }
    return (plain, Obfuscation.apply(plain))
}

@Test(arguments: [18, 19, 20])
func plainFrameInOneNotification(length: Int) {
    var assembler = FrameAssembler()
    let bytes = plainFrame(length: length)
    #expect(assembler.append(bytes) == RawFrame(family: .aa55, wasEncoded: false, bytes: bytes))
    #expect(assembler.discardedByteCount == 0)
}

@Test func plainAA66FrameIsRecognised() {
    var assembler = FrameAssembler()
    let bytes = plainFrame(header: 0x66, length: 20)
    #expect(assembler.append(bytes)?.family == .aa66)
}

@Test func encodedFrameInOneNotificationIsDecoded() {
    var assembler = FrameAssembler()
    let (plain, wire) = encodedFrame()
    #expect(assembler.append(wire) == RawFrame(family: .aa55, wasEncoded: true, bytes: plain))
}

@Test func encodedAA66FrameIsRecognised() {
    var assembler = FrameAssembler()
    let (plain, wire) = encodedFrame(header: 0x66)
    #expect(assembler.append(wire) == RawFrame(family: .aa66, wasEncoded: true, bytes: plain))
}

@Test func encodedFrameSplitAcrossNotificationsIsReassembled() {
    var assembler = FrameAssembler()
    let (plain, wire) = encodedFrame()
    #expect(assembler.append(Array(wire[0..<20])) == nil)
    #expect(assembler.append(Array(wire[20..<40])) == nil)
    #expect(assembler.append(Array(wire[40...]))?.bytes == plain)
    #expect(assembler.discardedByteCount == 0)
}

@Test func garbageWithoutHeaderIsDiscarded() {
    var assembler = FrameAssembler()
    #expect(assembler.append([0x01, 0x02, 0x03]) == nil)
    #expect(assembler.discardedByteCount == 3)
    #expect(assembler.append(plainFrame()) != nil)
}

@Test func emptyAndOneByteNotificationsAreIgnored() {
    var assembler = FrameAssembler()
    #expect(assembler.append([]) == nil)
    #expect(assembler.append([0xAA]) == nil)
    #expect(assembler.append(plainFrame()) != nil)
}

@Test func resetDropsPartialFrame() {
    var assembler = FrameAssembler()
    let (plain, wire) = encodedFrame()
    #expect(assembler.append(Array(wire[0..<20])) == nil)
    assembler.reset()
    #expect(assembler.discardedByteCount == 20)
    #expect(assembler.append(wire)?.bytes == plain)
}

@Test func lostFragmentDoesNotBlockTheNextFrame() {
    var assembler = FrameAssembler()
    let (plain, wire) = encodedFrame()
    // First frame loses its tail; the next frame then arrives complete.
    #expect(assembler.append(Array(wire[0..<40])) == nil)
    #expect(assembler.append(wire)?.bytes == plain)
    #expect(assembler.discardedByteCount == 40)
}

@Test func oversizedPlainNotificationIsDiscarded() {
    var assembler = FrameAssembler()
    #expect(assembler.append(plainFrame(length: 25)) == nil)
    #expect(assembler.discardedByteCount == 25)
    #expect(assembler.append(plainFrame()) != nil)
}
