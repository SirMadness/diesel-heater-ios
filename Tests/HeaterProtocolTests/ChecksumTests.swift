import Testing
@testable import HeaterProtocol

@Test func sum8OfEmptyIsZero() {
    #expect(Checksum.sum8([UInt8]()) == 0)
}

@Test func sum8AddsBytes() {
    #expect(Checksum.sum8([0x01, 0x02, 0x03]) == 0x06)
}

@Test func sum8WrapsAt256() {
    #expect(Checksum.sum8([0xFF, 0x02]) == 0x01)
}
