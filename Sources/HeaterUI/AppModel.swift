import Foundation
import HeaterBLE
import HeaterKit
import HeaterProtocol
import HeaterRelay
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
        /// A heater somewhere else, watched through a relay.
        case remote
    }

    public private(set) var source: Source = .none
    public private(set) var store: HeaterStore?
    /// The simulated heater behind demo mode, for the demo controls in Settings.
    public private(set) var demoTransport: MockTransport?
    /// Set while this phone monitors a heater remotely (source is `.remote`).
    public private(set) var remote: RemoteHeater?
    /// Set while this phone shares its heater through a relay.
    public private(set) var bridge: RelayBridge?
    /// The pairing in use for sharing; its link is what the other phone needs.
    public private(set) var sharing: RelayPairing?
    public private(set) var usesFahrenheit: Bool
    public private(set) var pin: PIN

    /// Minutes the heater may go unanswered before the phone at the heater
    /// warns the remote phone. Zero turns the warning off.
    public private(set) var silenceWarningMinutes: Int

    /// False where Bluetooth must not be touched (previews, the macOS demo).
    public let allowsBluetooth: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notifier = WarningNotifier()

    public static let silenceWarningChoices = [0, 1, 2, 5, 10, 15, 30]

    private enum Key {
        static let heater = "savedHeater"
        static let fahrenheit = "usesFahrenheit"
        static let pin = "pin"
        static let silenceWarning = "silenceWarningMinutes"
    }

    public init(allowsBluetooth: Bool = true, defaults: UserDefaults = .standard) {
        self.allowsBluetooth = allowsBluetooth
        self.defaults = defaults
        usesFahrenheit = defaults.bool(forKey: Key.fahrenheit)
        pin = (defaults.object(forKey: Key.pin) as? Int).flatMap(PIN.init) ?? .factoryDefault
        silenceWarningMinutes = defaults.object(forKey: Key.silenceWarning) as? Int ?? 2

        guard allowsBluetooth else { return }
        if let pairing = PairingVault.load(.remote) {
            openRemote(pairing)
        } else if let data = defaults.data(forKey: Key.heater),
                  let saved = try? JSONDecoder().decode(SavedHeater.self, from: data) {
            use(saved)
        }
    }

    public var heaterName: String {
        switch source {
        case .none: ""
        case .demo: "Demo heater"
        case .heater(let saved): saved.name
        case .remote: "Remote heater"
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

    /// Disconnects and forgets the current heater (or leaves demo mode, or
    /// stops remote monitoring), including any relay pairing.
    public func forgetHeater() {
        closeCurrent()
        defaults.removeObject(forKey: Key.heater)
        PairingVault.delete(.sharing)
        PairingVault.delete(.remote)
    }

    // MARK: - Relay

    /// Starts sharing the current heater through a relay, with a new channel
    /// and key. The other phone joins with `sharing.link`.
    public func startSharing(server: String, token: String) throws(RelayPairing.InputError) {
        guard store != nil else { return }
        let pairing = try RelayPairing.generate(server: server, token: token)
        stopSharing()
        // The demo heater's pairing is not kept: it is gone when the app closes.
        if source != .demo { PairingVault.save(pairing, in: .sharing) }
        startBridge(pairing)
    }

    public func setSilenceWarningMinutes(_ minutes: Int) {
        silenceWarningMinutes = max(0, minutes)
        defaults.set(silenceWarningMinutes, forKey: Key.silenceWarning)
        bridge?.silenceThreshold = silenceThreshold
    }

    private var silenceThreshold: TimeInterval? {
        silenceWarningMinutes > 0 ? TimeInterval(silenceWarningMinutes * 60) : nil
    }

    public func stopSharing() {
        bridge?.stop()
        bridge = nil
        sharing = nil
        PairingVault.delete(.sharing)
    }

    /// Starts monitoring a heater shared by another phone.
    public func startRemote(link: String) throws(RelayPairing.InputError) {
        let pairing = try RelayPairing(link: link)
        closeCurrent()
        PairingVault.save(pairing, in: .remote)
        openRemote(pairing)
    }

    private func openRemote(_ pairing: RelayPairing) {
        let remote = RemoteHeater(api: HTTPRelayAPI(pairing: pairing), key: pairing.key)
        self.remote = remote
        source = .remote
        notifier.prepare()
        remote.onWarning = { [notifier] warning in notifier.announce(warning) }
        remote.start()
    }

    private func startBridge(_ pairing: RelayPairing) {
        guard let store else { return }
        let bridge = RelayBridge(store: store, api: HTTPRelayAPI(pairing: pairing), key: pairing.key,
                                 silenceThreshold: silenceThreshold)
        self.bridge = bridge
        sharing = pairing
        bridge.start()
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
        if source != .demo, let pairing = PairingVault.load(.sharing) {
            startBridge(pairing)
        }
    }

    private func closeCurrent() {
        bridge?.stop()
        bridge = nil
        sharing = nil
        remote?.stop()
        remote = nil
        store?.disconnect()
        store = nil
        demoTransport = nil
        source = .none
    }
}
