import Foundation
import HeaterKit
import HeaterProtocol

/// The words the app uses for protocol values, kept in one place.
enum Wording {
    static func step(_ step: RunningStep) -> String {
        switch step {
        case .standby: "Off"
        case .selfTest: "Self-test"
        case .ignition: "Igniting"
        case .running: "Running"
        case .cooldown: "Cooling down"
        case .ventilation: "Ventilating"
        case .unknown(let value): "Unknown state (\(value))"
        }
    }

    static func command(_ command: Command) -> String {
        switch command {
        case .requestStatus: "Status request"
        case .setPower(true): "Start heater"
        case .setPower(false): "Stop heater"
        case .setMode(.level): "Switch to power level"
        case .setMode(.thermostat): "Switch to thermostat"
        case .setTarget(let value): "Set target to \(value)"
        }
    }

    /// The heater's own display shows faults as `E-0x`.
    static func faultCode(_ code: Int) -> String {
        "E-" + (code < 10 ? "0\(code)" : "\(code)")
    }

    static func temperature(_ celsius: Double, fahrenheit: Bool) -> String {
        let value = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°\(fahrenheit ? "F" : "C")"
    }

    static func voltage(_ volts: Double) -> String {
        String(format: "%.1f V", volts)
    }

    static func transportError(_ error: TransportError) -> String {
        switch error {
        case .notConnected: "Not connected."
        case .bluetoothOff: "Bluetooth is turned off."
        case .unauthorized: "This app is not allowed to use Bluetooth. Allow it in Settings."
        case .unsupported: "This device cannot use Bluetooth LE."
        case .heaterNotFound: "The heater was not found. Check it has power and is in range."
        case .timeout: "Connecting took too long."
        case .connectionFailed(let reason): reason
        }
    }

    static func failure(_ failure: HeaterStore.Failure) -> String {
        let name = command(failure.command)
        switch failure.error {
        case .noReply:
            return "The heater did not confirm “\(name)”. It may or may not have taken effect; the state shown is what the heater last reported."
        case .notConnected:
            return "“\(name)” was not sent: the heater is not connected."
        case .unreadableReply:
            return "The heater's reply to “\(name)” could not be understood."
        case .faultPresent(let code):
            return "Not started: the heater reports fault \(faultCode(code)). Clear the fault at the heater first."
        case .targetOutOfRange(let allowed):
            return "That value is outside the heater's range (\(allowed.lowerBound)–\(allowed.upperBound))."
        case .modeNotConfirmed:
            return "“\(name)” was not sent: the heater has not reported which mode it is in."
        case .transport(let error):
            return "“\(name)” was not sent. " + transportError(error)
        }
    }
}
