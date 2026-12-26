import Foundation
import HeaterProtocol

/// What a remote phone may ask the phone at the heater to do.
///
/// There is deliberately no "start" here. A remote phone cannot express a
/// start request at all, so no bug or tampering further along can turn one
/// into a start: the heater can only be started by someone standing at it.
public struct RemoteCommand: Codable, Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case stop
        /// Power level or target temperature in the heater's unit, by the heater's mode.
        case setTarget(Int)
    }

    public let id: UUID
    public let issuedAt: Date
    public let action: Action

    public init(id: UUID = UUID(), issuedAt: Date, action: Action) {
        self.id = id
        self.issuedAt = issuedAt
        self.action = action
    }
}

extension RemoteCommand.Action: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "stop":
            self = .stop
        case "setTarget":
            self = .setTarget(try container.decode(Int.self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container,
                                                   debugDescription: "Unknown remote action")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .stop:
            try container.encode("stop", forKey: .kind)
        case .setTarget(let value):
            try container.encode("setTarget", forKey: .kind)
            try container.encode(value, forKey: .value)
        }
    }
}

/// The outcome of one remote command, reported back inside the next status.
public struct RemoteCommandResult: Codable, Equatable, Sendable {
    public let id: UUID
    public let accepted: Bool
    /// Why it was refused, in plain words; nil when accepted.
    public let message: String?

    public init(id: UUID, accepted: Bool, message: String? = nil) {
        self.id = id
        self.accepted = accepted
        self.message = message
    }
}

/// What the phone at the heater tells a remote phone.
public struct RemoteReport: Codable, Equatable, Sendable {
    /// When the phone at the heater sent this.
    public var sentAt: Date
    /// Whether the heater is currently answering that phone. When false,
    /// `status` is history, not the heater's present state.
    public var heaterConnected: Bool
    /// The heater's most recent report to that phone, however old; nil if it
    /// has never reported.
    public var status: StatusPayload?
    /// When the heater made that report.
    public var statusDate: Date?
    public var lastResult: RemoteCommandResult?
    /// Set while the phone at the heater is raising a warning.
    public var warning: RemoteWarning?

    public init(sentAt: Date, heaterConnected: Bool, status: StatusPayload? = nil,
                statusDate: Date? = nil, lastResult: RemoteCommandResult? = nil,
                warning: RemoteWarning? = nil) {
        self.sentAt = sentAt
        self.heaterConnected = heaterConnected
        self.status = status
        self.statusDate = statusDate
        self.lastResult = lastResult
        self.warning = warning
    }
}

/// A warning the phone at the heater sends to the remote phone.
public struct RemoteWarning: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The heater has not answered the phone beside it for the set time.
        case heaterNotResponding
    }

    public var kind: Kind
    /// When the heater last answered, or when checking began if it never has.
    public var since: Date
    /// The silence, in seconds, that was allowed before warning.
    public var threshold: TimeInterval

    public init(kind: Kind, since: Date, threshold: TimeInterval) {
        self.kind = kind
        self.since = since
        self.threshold = threshold
    }
}

/// Decides when the heater has been silent long enough to warn about.
public struct SilenceWatch: Sendable {
    /// Allowed silence in seconds; nil turns the warning off.
    public var threshold: TimeInterval?
    /// When checking began. Silence before this does not count, so a phone
    /// that has only just started sharing does not warn straight away.
    public let startedAt: Date

    public init(threshold: TimeInterval?, startedAt: Date) {
        self.threshold = threshold
        self.startedAt = startedAt
    }

    /// - Parameter lastResponse: when the heater last answered, if ever.
    public func warning(lastResponse: Date?, now: Date) -> RemoteWarning? {
        guard let threshold, threshold > 0 else { return nil }
        let since = max(lastResponse ?? startedAt, startedAt)
        guard now.timeIntervalSince(since) >= threshold else { return nil }
        return RemoteWarning(kind: .heaterNotResponding, since: since, threshold: threshold)
    }
}

/// `HeaterStatus` in a form that can be sent as JSON.
public struct StatusPayload: Codable, Equatable, Sendable {
    public var isOn: Bool
    public var step: UInt8
    public var mode: UInt8
    public var level: Int
    public var targetTemperature: Int?
    /// Absent means Celsius.
    public var targetUnit: TemperatureUnit?
    public var supplyVoltage: Double
    public var caseTemperature: Int
    public var cabinTemperature: Double
    public var altitude: Int
    public var errorCode: Int

    public init(_ status: HeaterStatus) {
        isOn = status.isOn
        step = status.step.rawValue
        mode = status.mode.rawValue
        level = status.level
        targetTemperature = status.targetTemperature
        targetUnit = status.targetUnit
        supplyVoltage = status.supplyVoltage
        caseTemperature = status.caseTemperature
        cabinTemperature = status.cabinTemperature
        altitude = status.altitude
        errorCode = status.errorCode
    }

    public var status: HeaterStatus {
        HeaterStatus(isOn: isOn, step: RunningStep(rawValue: step), mode: RunningMode(rawValue: mode),
                     level: level, targetTemperature: targetTemperature,
                     targetUnit: targetUnit ?? .celsius, supplyVoltage: supplyVoltage,
                     caseTemperature: caseTemperature, cabinTemperature: cabinTemperature,
                     altitude: altitude, errorCode: errorCode)
    }
}

/// Decides whether a remote command that arrived may be acted on.
///
/// A command is refused if it was issued too long ago (it may have sat in the
/// relay, and the situation it was meant for has passed) or if it has been
/// seen before (a repeat delivery or a replay).
public struct RemoteCommandGate: Sendable {
    public enum Refusal: Equatable, Sendable {
        case tooOld
        case alreadySeen
    }

    /// How old a command may be, and how far ahead of this phone's clock.
    public var maxAge: TimeInterval
    private var seen: [UUID] = []
    private let memory = 64

    public init(maxAge: TimeInterval = 60) {
        self.maxAge = maxAge
    }

    public mutating func admit(_ command: RemoteCommand, now: Date) -> Refusal? {
        if seen.contains(command.id) { return .alreadySeen }
        seen.append(command.id)
        if seen.count > memory { seen.removeFirst(seen.count - memory) }

        let age = now.timeIntervalSince(command.issuedAt)
        if age > maxAge || age < -maxAge { return .tooOld }
        return nil
    }
}
