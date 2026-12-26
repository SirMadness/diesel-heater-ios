import Foundation
import HeaterBLE
import HeaterKit
import HeaterProtocol
import Observation

/// App-wide state: which heater is in use, the user's settings, and the
/// store for the current heater.
@MainActor
@Observable
public final class AppModel {
    public struct SavedHeater: Codable, Equatable, Sendable {
        public let id: UUID
        public let name: String
    }

    public enum Source: Equatable, Sendable {
        case none
        /// The built-in simulated heater.
        case demo
        case heater(SavedHeater)
    }

    public private(set) var source: Source = .none
    public private(set) var store: HeaterStore?
    /// The simulated heater behind demo mode, for the demo controls in Settings.
    public private(set) var demoTransport: MockTransport?
    public private(set) var usesFahrenheit: Bool
    public private(set) var pin: PIN

    /// False where Bluetooth must not be touched (previews, the macOS demo).
    public let allowsBluetooth: Bool

    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let heater = "savedHeater"
        static let fahrenheit = "usesFahrenheit"
        static let pin = "pin"
    }

    public init(allowsBluetooth: Bool = true, defaults: UserDefaults = .standard) {
        self.allowsBluetooth = allowsBluetooth
        self.defaults = defaults
        usesFahrenheit = defaults.bool(forKey: Key.fahrenheit)
        pin = (defaults.object(forKey: Key.pin) as? Int).flatMap(PIN.init) ?? .factoryDefault

        if allowsBluetooth,
           let data = defaults.data(forKey: Key.heater),
           let saved = try? JSONDecoder().decode(SavedHeater.self, from: data) {
            use(saved)
        }
    }

    public var heaterName: String {
        switch source {
        case .none: ""
        case .demo: "Demo heater"
        case .heater(let saved): saved.name
        }
    }

    /// Remembers a heater picked in the scanner and connects to it.
    public func select(id: UUID, name: String) {
        let saved = SavedHeater(id: id, name: name)
        if let data = try? JSONEncoder().encode(saved) {
            defaults.set(data, forKey: Key.heater)
        }
        use(saved)
    }

    public func startDemo() {
        closeCurrent()
        let transport = MockTransport()
        transport.connectDelay = .milliseconds(600)
        transport.replyDelay = .milliseconds(150)
        demoTransport = transport
        source = .demo
        open(transport)
    }

    /// Disconnects and forgets the current heater (or leaves demo mode).
    public func forgetHeater() {
        closeCurrent()
        defaults.removeObject(forKey: Key.heater)
    }

    public func setUsesFahrenheit(_ value: Bool) {
        usesFahrenheit = value
        defaults.set(value, forKey: Key.fahrenheit)
    }

    public func setPIN(_ newPIN: PIN) {
        pin = newPIN
        defaults.set(newPIN.value, forKey: Key.pin)
        store?.pin = newPIN
    }

    private func use(_ saved: SavedHeater) {
        closeCurrent()
        source = .heater(saved)
        open(BLETransport(peripheralID: saved.id))
    }

    private func open(_ transport: any HeaterTransport) {
        // The simulated heater always uses the factory PIN.
        let store = HeaterStore(transport: transport, pin: source == .demo ? .factoryDefault : pin)
        self.store = store
        store.connect()
    }

    private func closeCurrent() {
        store?.disconnect()
        store = nil
        demoTransport = nil
        source = .none
    }
}
