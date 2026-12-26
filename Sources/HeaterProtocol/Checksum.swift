/// Checksums used by heater frames.
///
/// Which checksum each frame family uses, and over which bytes, is still to be
/// confirmed from captures (see docs/PROJECT_PLAN.md, Phase 1).
public enum Checksum {
    /// Sum of all bytes, truncated to 8 bits.
    public static func sum8(_ bytes: some Sequence<UInt8>) -> UInt8 {
        bytes.reduce(0, &+)
    }
}
