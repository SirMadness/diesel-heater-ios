/// The 4-digit PIN that travels inside every command frame.
public struct PIN: Sendable, Hashable {
    public let value: Int

    public init?(_ value: Int) {
        guard (0...9999).contains(value) else { return nil }
        self.value = value
    }

    /// The PIN heaters ship with.
    public static let factoryDefault = PIN(1234)!

    var high: UInt8 { UInt8(value / 100) }
    var low: UInt8 { UInt8(value % 100) }
}

/// How the heater regulates its output.
public enum ControlMode: UInt8, Sendable, Equatable, CaseIterable {
    /// Fixed power level.
    case level = 1
    /// Target cabin temperature.
    case thermostat = 2
}

/// Value ranges the heater accepts, per the draft spec (docs/protocol.md §2).
public enum Limits {
    public static let level = 1...10
    public static let temperatureCelsius = 8...36
    /// The Celsius range converted. Not confirmed on the heater.
    public static let temperatureFahrenheit = 46...97

    public static func temperature(in unit: TemperatureUnit) -> ClosedRange<Int> {
        unit == .fahrenheit ? temperatureFahrenheit : temperatureCelsius
    }
}

public enum TemperatureUnit: String, Sendable, Equatable, Codable {
    case celsius
    case fahrenheit
}

/// A command sent from the phone to the heater.
///
/// All status variants share this 8-byte frame (docs/protocol.md §2):
/// `AA 55`, PIN high, PIN low, command, argument low, argument high, checksum.
public enum Command: Sendable, Equatable {
    case requestStatus
    case setMode(ControlMode)
    case setPower(Bool)
    /// A level (1–10) or a temperature in the heater's own unit; the heater interprets it by its
    /// current mode.
    case setTarget(UInt8)

    public var code: UInt8 {
        switch self {
        case .requestStatus: 1
        case .setMode: 2
        case .setPower: 3
        case .setTarget: 4
        }
    }

    public var argument: UInt16 {
        switch self {
        case .requestStatus: 0
        case .setMode(let mode): UInt16(mode.rawValue)
        case .setPower(let on): on ? 1 : 0
        case .setTarget(let value): UInt16(value)
        }
    }

    public static let frameLength = 8

    public func frame(pin: PIN) -> [UInt8] {
        var frame: [UInt8] = [
            0xAA, 0x55, pin.high, pin.low, code,
            UInt8(argument & 0xFF), UInt8(argument >> 8),
        ]
        frame.append(Checksum.sum8(frame[2...]))
        return frame
    }

    /// Parses a command frame. Used by the simulated heater and by tests.
    /// Returns nil for anything malformed or not understood.
    public static func parse(_ frame: [UInt8]) -> (command: Command, pin: PIN)? {
        guard frame.count == frameLength, frame[0] == 0xAA, frame[1] == 0x55,
              Checksum.sum8(frame[2...6]) == frame[7],
              frame[2] <= 99, frame[3] <= 99,
              let pin = PIN(Int(frame[2]) * 100 + Int(frame[3]))
        else { return nil }
        let argument = UInt16(frame[5]) | UInt16(frame[6]) << 8
        let command: Command
        switch (frame[4], argument) {
        case (1, _): command = .requestStatus
        case (2, 1): command = .setMode(.level)
        case (2, 2): command = .setMode(.thermostat)
        case (3, 0): command = .setPower(false)
        case (3, 1): command = .setPower(true)
        case (4, 0...255): command = .setTarget(UInt8(argument))
        default: return nil
        }
        return (command, pin)
    }
}
