/// Where the heater is in its run cycle (docs/protocol.md §4, byte 5).
public enum RunningStep: Sendable, Equatable {
    case standby
    case selfTest
    case ignition
    case running
    case cooldown
    case ventilation
    case unknown(UInt8)

    public init(rawValue: UInt8) {
        switch rawValue {
        case 0: self = .standby
        case 1: self = .selfTest
        case 2: self = .ignition
        case 3: self = .running
        case 4: self = .cooldown
        case 6: self = .ventilation
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: UInt8 {
        switch self {
        case .standby: 0
        case .selfTest: 1
        case .ignition: 2
        case .running: 3
        case .cooldown: 4
        case .ventilation: 6
        case .unknown(let value): value
        }
    }
}

/// The mode the heater reports (docs/protocol.md §4, byte 8).
public enum RunningMode: Sendable, Equatable {
    /// Reported as 0: manual, or no mode because the heater is off.
    case none
    case level
    case thermostat
    case unknown(UInt8)

    public init(rawValue: UInt8) {
        switch rawValue {
        case 0: self = .none
        case 1: self = .level
        case 2: self = .thermostat
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: UInt8 {
        switch self {
        case .none: 0
        case .level: 1
        case .thermostat: 2
        case .unknown(let value): value
        }
    }

    public var controlMode: ControlMode? {
        switch self {
        case .level: .level
        case .thermostat: .thermostat
        case .none, .unknown: nil
        }
    }
}

/// What the heater reported in one status frame. This holds only the fields
/// the app's first version needs; every status layout carries all of them.
public struct HeaterStatus: Sendable, Equatable {
    public var isOn: Bool
    public var step: RunningStep
    public var mode: RunningMode
    /// Power level, 1–10.
    public var level: Int
    /// Target cabin temperature in `targetUnit`; nil unless in thermostat mode.
    public var targetTemperature: Int?
    /// The unit the heater is set to. Targets are read and sent in this unit.
    public var targetUnit: TemperatureUnit
    public var supplyVoltage: Double
    /// Heater body temperature, °C.
    public var caseTemperature: Int
    /// Cabin air temperature, °C.
    public var cabinTemperature: Double
    /// Altitude in metres.
    public var altitude: Int
    /// 0 means no fault. The meaning of other codes is not yet confirmed.
    public var errorCode: Int

    public init(isOn: Bool = false, step: RunningStep = .standby, mode: RunningMode = .level,
                level: Int = 1, targetTemperature: Int? = nil,
                targetUnit: TemperatureUnit = .celsius, supplyVoltage: Double = 12.6,
                caseTemperature: Int = 20, cabinTemperature: Double = 20, altitude: Int = 0,
                errorCode: Int = 0) {
        self.isOn = isOn
        self.step = step
        self.mode = mode
        self.level = level
        self.targetTemperature = targetTemperature
        self.targetUnit = targetUnit
        self.supplyVoltage = supplyVoltage
        self.caseTemperature = caseTemperature
        self.cabinTemperature = cabinTemperature
        self.altitude = altitude
        self.errorCode = errorCode
    }

    public var hasFault: Bool { errorCode != 0 }
}
