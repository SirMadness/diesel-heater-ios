@preconcurrency import CoreBluetooth
import Foundation
import HeaterKit
import Observation

/// Finds nearby Bluetooth LE devices so the user can pick their heater.
///
/// It lists every named device rather than filtering by the heater's service,
/// because it is not yet known whether the heater advertises that service.
/// Devices that do advertise it are flagged and sorted first.
@MainActor
@Observable
public final class BLEScanner: NSObject, @preconcurrency CBCentralManagerDelegate {
    public struct Device: Identifiable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        public var rssi: Int
        public var advertisesHeaterService: Bool
    }

    public private(set) var devices: [Device] = []
    /// Set when Bluetooth cannot be used (off, not permitted, unsupported).
    public private(set) var problem: TransportError?
    public private(set) var isScanning = false

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var wantsScan = false

    public override init() {
        super.init()
    }

    /// Starts scanning. The first call makes iOS ask for Bluetooth permission.
    public func start() {
        wantsScan = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        }
        scanIfReady()
    }

    public func stop() {
        wantsScan = false
        if isScanning { central?.stopScan() }
        isScanning = false
    }

    private func scanIfReady() {
        guard let central else { return }
        problem = TransportError.blocking(central.state)
        guard wantsScan, central.state == .poweredOn, !isScanning else { return }
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { isScanning = false }
        scanIfReady()
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let name = advertisedName ?? peripheral.name, !name.isEmpty else { return }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let device = Device(id: peripheral.identifier, name: name, rssi: RSSI.intValue,
                            advertisesHeaterService: services.contains(HeaterGATT.service))
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        devices.sort {
            if $0.advertisesHeaterService != $1.advertisesHeaterService {
                return $0.advertisesHeaterService
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
