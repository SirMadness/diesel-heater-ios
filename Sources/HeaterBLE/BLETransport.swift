@preconcurrency import CoreBluetooth
import Foundation
import HeaterKit

/// Carries heater frames over Bluetooth LE to one known peripheral.
///
/// Written from the draft spec and compiled, but not yet run against a
/// heater. Whether writes need a response is read from the characteristic's
/// properties rather than assumed.
@MainActor
public final class BLETransport: NSObject, HeaterTransport,
    @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {

    public var onEvent: (@MainActor (TransportEvent) -> Void)?

    /// How long `connect()` may take in total, including finding the heater.
    public var connectTimeout: Duration = .seconds(15)

    private let peripheralID: UUID
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var connectContinuation: CheckedContinuation<Void, any Error>?
    private var timeoutTask: Task<Void, Never>?
    private var isReady = false

    /// - Parameter peripheralID: the identifier iOS gave the heater when it
    ///   was picked in the scanner. It is stable on one phone.
    public init(peripheralID: UUID) {
        self.peripheralID = peripheralID
        super.init()
    }

    // MARK: - HeaterTransport

    public func connect() async throws(TransportError) {
        if isReady { return }
        tearDown()
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                connectContinuation = continuation
                let timeout = connectTimeout
                timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.finishConnect(.failure(self?.peripheral == nil ? .heaterNotFound : .timeout))
                }
                if central == nil {
                    central = CBCentralManager(delegate: self, queue: .main)
                }
                proceedIfPoweredOn()
            }
        } catch let error as TransportError {
            throw error
        } catch {
            throw .connectionFailed(error.localizedDescription)
        }
    }

    public func disconnect() {
        finishConnect(.failure(.notConnected))
        tearDown()
    }

    public func send(_ bytes: [UInt8]) throws(TransportError) {
        guard isReady, let peripheral, let characteristic else { throw .notConnected }
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(Data(bytes), for: characteristic, type: type)
    }

    // MARK: - Connection steps

    private func proceedIfPoweredOn() {
        guard connectContinuation != nil, let central else { return }
        if let problem = TransportError.blocking(central.state) {
            finishConnect(.failure(problem))
            return
        }
        guard central.state == .poweredOn else { return }  // wait for the state callback

        if let known = central.retrievePeripherals(withIdentifiers: [peripheralID]).first {
            begin(with: known)
        } else {
            central.scanForPeripherals(withServices: nil)
        }
    }

    private func begin(with peripheral: CBPeripheral) {
        guard let central else { return }
        self.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
    }

    private func finishConnect(_ result: Result<Void, TransportError>) {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        switch result {
        case .success:
            isReady = true
            continuation.resume()
        case .failure(let error):
            tearDown()
            continuation.resume(throwing: error)
        }
    }

    private func tearDown() {
        isReady = false
        timeoutTask?.cancel()
        timeoutTask = nil
        if let central, central.state == .poweredOn {
            if central.isScanning { central.stopScan() }
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        peripheral?.delegate = nil
        peripheral = nil
        characteristic = nil
    }

    /// The link dropped after it had been established.
    private func linkDropped() {
        guard isReady else { return }
        tearDown()
        onEvent?(.disconnected)
    }

    // MARK: - CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if connectContinuation != nil {
            proceedIfPoweredOn()
        } else if central.state != .poweredOn {
            linkDropped()
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard peripheral.identifier == peripheralID, self.peripheral == nil else { return }
        central.stopScan()
        begin(with: peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([HeaterGATT.service])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                               error: (any Error)?) {
        finishConnect(.failure(.connectionFailed(error?.localizedDescription ?? "Could not connect")))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: (any Error)?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        if connectContinuation != nil {
            finishConnect(.failure(.connectionFailed(error?.localizedDescription ?? "Disconnected while connecting")))
        } else {
            linkDropped()
        }
    }

    // MARK: - CBPeripheralDelegate

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == HeaterGATT.service }) else {
            finishConnect(.failure(.connectionFailed("This device does not offer the heater service (FFE0)")))
            return
        }
        peripheral.discoverCharacteristics([HeaterGATT.characteristic], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: (any Error)?) {
        guard let found = service.characteristics?.first(where: { $0.uuid == HeaterGATT.characteristic }) else {
            finishConnect(.failure(.connectionFailed("This device does not offer the heater characteristic (FFE1)")))
            return
        }
        characteristic = found
        peripheral.setNotifyValue(true, for: found)
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didUpdateNotificationStateFor characteristic: CBCharacteristic,
                           error: (any Error)?) {
        if let error {
            finishConnect(.failure(.connectionFailed(error.localizedDescription)))
        } else if characteristic.isNotifying {
            finishConnect(.success(()))
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                           error: (any Error)?) {
        guard isReady, let value = characteristic.value, !value.isEmpty else { return }
        onEvent?(.received([UInt8](value)))
    }
}
