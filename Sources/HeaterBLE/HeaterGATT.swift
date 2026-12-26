@preconcurrency import CoreBluetooth
import HeaterKit

/// GATT identifiers from the draft spec (docs/protocol.md §1). Not yet
/// confirmed on the target heater.
public enum HeaterGATT {
    public static let service = CBUUID(string: "FFE0")
    public static let characteristic = CBUUID(string: "FFE1")
}

extension TransportError {
    /// The error for a Bluetooth state that rules out connecting, or nil if
    /// Bluetooth is usable or its state is not known yet.
    static func blocking(_ state: CBManagerState) -> TransportError? {
        switch state {
        case .poweredOff: .bluetoothOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        case .poweredOn, .unknown, .resetting: nil
        @unknown default: nil
        }
    }
}
