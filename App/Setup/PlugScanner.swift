import CoreBluetooth
import Foundation
import Observation
import OhmKit

/// Looks for new plugs nearby. Creating the central manager makes the system ask for the
/// Bluetooth permission, so that waits until `start`.
@Observable
final class PlugScanner: NSObject {
    enum Status { case starting, ready, off, denied, unsupported }

    struct FoundPlug: Identifiable, Equatable {
        /// CoreBluetooth's ID for it, which only means something on this device.
        let id: UUID
        var advertisement: PlugAdvertisement
        /// Signal strength in dBm.
        var rssi: Int

        var title: String { advertisement.model ?? "Shelly device" }
        /// The end of the address, as printed on the plug, to tell two alike apart.
        var shortAddress: String { advertisement.mac.suffix(6).uppercased() }
    }

    private(set) var status = Status.starting
    /// In the order they were found, so rows don't jump around.
    private(set) var plugs: [FoundPlug] = []

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var channels: [UUID: BluetoothPlugChannel] = [:]
    @ObservationIgnored private var lastSeen: [UUID: Date] = [:]
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var cleanup: Task<Void, Never>?

    func start() {
        wantsScan = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else {
            scanIfPossible()
        }
        cleanup?.cancel()
        cleanup = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.removeGone()
            }
        }
    }

    func stop() {
        wantsScan = false
        cleanup?.cancel()
        if central?.state == .poweredOn { central?.stopScan() }
    }

    func channel(for plug: FoundPlug) -> BluetoothPlugChannel? {
        guard let central, let peripheral = peripherals[plug.id] else { return nil }
        // Turning Bluetooth off and on can replace the peripheral, and the old one no longer works.
        if let existing = channels[plug.id], existing.peripheral === peripheral { return existing }
        let channel = BluetoothPlugChannel(central: central, peripheral: peripheral)
        channels[plug.id] = channel
        return channel
    }

    private func scanIfPossible() {
        guard wantsScan, let central, central.state == .poweredOn else { return }
        // Repeats keep the signal strength fresh, and show when a plug locks.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    /// Drops plugs that went quiet, e.g. because they were unplugged.
    private func removeGone() {
        let gone = plugs.filter { (lastSeen[$0.id] ?? .distantPast).timeIntervalSinceNow < -15 }
        if !gone.isEmpty { plugs.removeAll { gone.contains($0) } }
    }

    private func note(_ peripheral: CBPeripheral, _ advertisement: PlugAdvertisement, rssi: Int) {
        peripherals[peripheral.identifier] = peripheral
        lastSeen[peripheral.identifier] = .now
        guard let index = plugs.firstIndex(where: { $0.id == peripheral.identifier }) else {
            plugs.append(FoundPlug(id: peripheral.identifier, advertisement: advertisement, rssi: rssi))
            return
        }
        // Many times a second, so only redraw for something visible.
        if plugs[index].advertisement != advertisement { plugs[index].advertisement = advertisement }
        if abs(plugs[index].rssi - rssi) >= 8 { plugs[index].rssi = rssi }
    }
}

extension PlugScanner: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        status = switch central.state {
        case .poweredOn: .ready
        case .poweredOff: .off
        case .unauthorized: .denied
        case .unsupported: .unsupported
        default: .starting
        }
        if central.state == .poweredOn {
            scanIfPossible()
        } else {
            plugs = []
            channels.values.forEach { $0.bluetoothTurnedOff() }
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let advertisement = PlugAdvertisement(
                manufacturerData: data,
                name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
              ),
              RSSI.intValue < 0 // 127 means unknown.
        else { return }
        note(peripheral, advertisement, rssi: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        channels[peripheral.identifier]?.didConnect()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        channels[peripheral.identifier]?.didFailToConnect(error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        channels[peripheral.identifier]?.didDisconnect()
    }
}
