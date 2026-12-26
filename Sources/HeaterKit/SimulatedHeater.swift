import HeaterProtocol

/// A scripted stand-in for a real heater: takes command frames, returns
/// status frames.
///
/// Time is counted in status requests rather than seconds, so behaviour is
/// the same in a fast test and in the running app. Its behaviour follows the
/// draft spec and plain guesses where the spec is silent (for example, a wrong
/// PIN gets no reply); none of it is confirmed against a real heater.
public struct SimulatedHeater: Sendable {
    public var status: HeaterStatus
    public var pin: PIN
    /// Status requests spent in each of self-test, ignition and cooldown.
    public var requestsPerPhase: Int
    public var ambientTemperature: Double

    private var phaseProgress = 0
    private var selectedTemperature = 20

    public init(status: HeaterStatus = HeaterStatus(), pin: PIN = .factoryDefault,
                requestsPerPhase: Int = 3, ambientTemperature: Double = 12) {
        self.status = status
        self.pin = pin
        self.requestsPerPhase = requestsPerPhase
        self.ambientTemperature = ambientTemperature
        self.status.cabinTemperature = ambientTemperature
        self.status.caseTemperature = Int(ambientTemperature)
        if let target = status.targetTemperature { selectedTemperature = target }
    }

    /// Returns the reply frame, or nil if the heater would stay silent.
    public mutating func handle(commandFrame: [UInt8], codec: some StatusCodec) -> [UInt8]? {
        guard let (command, framePIN) = Command.parse(commandFrame), framePIN == pin else {
            return nil
        }
        apply(command)
        return codec.encode(status, echoing: command.code)
    }

    /// Puts the heater into a fault, shutting it down if it was running.
    public mutating func injectFault(code: Int) {
        status.errorCode = code
        if status.isOn { beginCooldown() }
    }

    public mutating func clearFault() {
        status.errorCode = 0
    }

    private mutating func apply(_ command: Command) {
        switch command {
        case .requestStatus:
            advance()
        case .setMode(let mode):
            switch mode {
            case .level:
                status.mode = .level
                status.targetTemperature = nil
            case .thermostat:
                status.mode = .thermostat
                status.targetTemperature = selectedTemperature
            }
        case .setPower(true):
            guard !status.isOn, !status.hasFault else { return }
            status.isOn = true
            status.step = .selfTest
            phaseProgress = 0
        case .setPower(false):
            guard status.isOn else { return }
            beginCooldown()
        case .setTarget(let value):
            switch status.mode {
            case .thermostat:
                guard Limits.temperature(in: status.targetUnit).contains(Int(value)) else { return }
                selectedTemperature = Int(value)
                status.targetTemperature = Int(value)
            case .level:
                guard Limits.level.contains(Int(value)) else { return }
                status.level = Int(value)
            case .none, .unknown:
                return
            }
        }
    }

    private mutating func beginCooldown() {
        status.isOn = false
        status.step = .cooldown
        phaseProgress = 0
    }

    private mutating func advance() {
        switch status.step {
        case .selfTest:
            stepPhase(next: .ignition)
        case .ignition:
            status.caseTemperature = min(status.caseTemperature + 25, 180)
            stepPhase(next: .running)
        case .running:
            status.caseTemperature = min(status.caseTemperature + 25, 180)
            status.cabinTemperature = min(status.cabinTemperature + 0.5, 30)
        case .cooldown:
            status.caseTemperature = max(status.caseTemperature - 40, Int(ambientTemperature))
            stepPhase(next: .standby)
        case .standby, .ventilation, .unknown:
            status.caseTemperature = max(status.caseTemperature - 10, Int(ambientTemperature))
            status.cabinTemperature = max(status.cabinTemperature - 0.25, ambientTemperature)
        }
    }

    private mutating func stepPhase(next: RunningStep) {
        phaseProgress += 1
        if phaseProgress >= requestsPerPhase {
            status.step = next
            phaseProgress = 0
        }
    }
}
