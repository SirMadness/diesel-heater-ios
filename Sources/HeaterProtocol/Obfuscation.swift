/// The XOR encoding some controllers apply to 48-byte status frames
/// (docs/protocol.md §3). Each byte is XORed with the ASCII text `password`,
/// repeating. Applying it twice returns the original bytes.
public enum Obfuscation {
    public static let key: [UInt8] = Array("password".utf8)

    public static func apply(_ bytes: [UInt8]) -> [UInt8] {
        bytes.enumerated().map { index, byte in byte ^ key[index % key.count] }
    }
}
