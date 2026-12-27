/// What the heater's fault codes mean, from the fault table in the Vevor
/// manual for the XMZ-D1 / XMZ-D2 controllers (docs/protocol.md §6). The
/// manual lists no code 2 or 7.
public enum FaultCode {
    /// A short description, or nil for a code the manual does not list.
    public static func meaning(_ code: Int) -> String? {
        switch code {
        case 1: "abnormal supply voltage (below 9 V or above 18 V)"
        case 3: "ignition plug fault"
        case 4: "fuel pump fault"
        case 5: "high temperature protection"
        case 6: "fan fault"
        case 8: "flame out, lack of fuel"
        case 9: "overheat protection sensor fault"
        case 10: "second start attempt failed"
        default: nil
        }
    }
}
