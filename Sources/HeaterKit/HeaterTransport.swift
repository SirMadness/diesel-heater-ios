public enum TransportError: Error, Equatable, Sendable {
    case notConnected
    case bluetoothOff
    /// The user has not allowed the app to use Bluetooth.
    case unauthorized
    /// This device has no usable Bluetooth LE.
    case unsupported
    case heaterNotFound
    case timeout
    case connectionFailed(String)

    /// True when retrying cannot help until the user changes something.
    public var isPermanent: Bool {
        switch self {
        case .unauthorized, .unsupported: true
        default: false
        }
    }
}

public enum TransportEvent: Sendable, Equatable {
    /// One notification's worth of bytes from the heater.
    case received([UInt8])
    /// The link dropped without `disconnect()` being called.
    case disconnected
}

/// A byte pipe to one heater. Knows nothing about frames or commands.
@MainActor
public protocol HeaterTransport: AnyObject {
    var onEvent: (@MainActor (TransportEvent) -> Void)? { get set }

    /// Returns once the link is ready to carry commands.
    func connect() async throws(TransportError)
    func disconnect()
    func send(_ bytes: [UInt8]) throws(TransportError)
}
