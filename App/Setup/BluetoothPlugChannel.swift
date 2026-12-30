import CoreBluetooth
import Foundation
import OhmKit

/// A Bluetooth connection to one plug. `PlugScanner` owns the central manager and passes on
/// what it says about this plug.
///
/// CoreBluetooth reports back through delegate calls. Each operation waits for exactly one of
/// them, and always ends: with the event, a timeout, a disconnect or a cancellation.
@MainActor
final class BluetoothPlugChannel: NSObject, PlugChannel {
    private enum Event: Equatable {
        case connect, disconnect, services, characteristics, canWrite
        case read(CBUUID), write(CBUUID)
    }

    private struct Pending {
        var id: Int
        var event: Event
        var continuation: CheckedContinuation<Data, Error>
        var timeout: Task<Void, Never>
    }

    private static let service = CBUUID(string: PlugCharacteristic.service)

    private let central: CBCentralManager
    let peripheral: CBPeripheral
    private var characteristics: [PlugCharacteristic: CBCharacteristic] = [:]
    private var pending: Pending?
    private var lastID = 0

    init(central: CBCentralManager, peripheral: CBPeripheral) {
        self.central = central
        self.peripheral = peripheral
        super.init()
        peripheral.delegate = self
    }

    // MARK: PlugChannel

    func connect() async throws {
        if isConnected { return }
        guard central.state == .poweredOn else { throw PlugLinkError.bluetoothOff }
        characteristics = [:]
        // CoreBluetooth itself never gives up connecting. If this fails, `PlugRPC` hangs up.
        if peripheral.state != .connected {
            _ = try await wait(for: .connect, seconds: 15) { central.connect(peripheral) }
        }
        _ = try await wait(for: .services, seconds: 10) { peripheral.discoverServices([Self.service]) }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            throw PlugLinkError.setupClosed // A locked plug still connects, but offers nothing.
        }
        _ = try await wait(for: .characteristics, seconds: 10) { peripheral.discoverCharacteristics(nil, for: service) }
        for kind in PlugCharacteristic.allCases {
            characteristics[kind] = service.characteristics?.first { $0.uuid == CBUUID(string: kind.rawValue) }
        }
        guard isConnected else { throw PlugLinkError.setupClosed }
    }

    private var isConnected: Bool {
        peripheral.state == .connected && characteristics.count == PlugCharacteristic.allCases.count
    }

    func write(_ data: Data, to kind: PlugCharacteristic) async throws {
        let target = try characteristic(kind)
        let type: CBCharacteristicWriteType = target.properties.contains(.write) ? .withResponse : .withoutResponse
        // The plug joins separate writes together. Keeping each within one packet avoids "long"
        // writes, which it may not support.
        let packet = max(20, min(
            peripheral.maximumWriteValueLength(for: .withoutResponse),
            peripheral.maximumWriteValueLength(for: type)
        ))
        var rest = data[...]
        while !rest.isEmpty {
            let part = Data(rest.prefix(packet))
            rest = rest.dropFirst(packet)
            if type == .withResponse {
                _ = try await wait(for: .write(target.uuid), seconds: 10) { peripheral.writeValue(part, for: target, type: type) }
            } else {
                if !peripheral.canSendWriteWithoutResponse {
                    _ = try await wait(for: .canWrite, seconds: 10) {}
                }
                guard isConnected else { throw PlugLinkError.disconnected }
                peripheral.writeValue(part, for: target, type: type)
            }
        }
    }

    func read(_ kind: PlugCharacteristic) async throws -> Data {
        let target = try characteristic(kind)
        return try await wait(for: .read(target.uuid), seconds: 10) { peripheral.readValue(for: target) }
    }

    /// Runs in its own task, so it also works from a cancelled one.
    func disconnect() async {
        await Task {
            characteristics = [:]
            guard peripheral.state != .disconnected else { return }
            // Waiting for the event keeps it from being taken for a drop of the next connection.
            _ = try? await wait(for: .disconnect, seconds: 3) { central.cancelPeripheralConnection(peripheral) }
        }.value
    }

    private func characteristic(_ kind: PlugCharacteristic) throws -> CBCharacteristic {
        guard isConnected, let found = characteristics[kind] else { throw PlugLinkError.disconnected }
        return found
    }

    // MARK: Waiting for CoreBluetooth

    private func wait(for event: Event, seconds: Int, start: () -> Void) async throws -> Data {
        try Task.checkCancellation()
        finish(throwing: PlugLinkError.disconnected) // Never two at once: `PlugRPC` runs one call at a time.
        lastID += 1
        let id = lastID
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { self?.finish(id: id, throwing: PlugLinkError.timedOut) }
                }
                pending = Pending(id: id, event: event, continuation: continuation, timeout: timeout)
                start()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id: id, throwing: CancellationError()) }
        }
    }

    /// Ends the current wait if it's for `event`. Late events of an earlier one are ignored.
    private func finish(_ event: Event, _ data: Data = Data(), error: Error? = nil) {
        guard pending?.event == event else { return }
        if let error { finish(throwing: Self.linkError(error)) } else { take()?.resume(returning: data) }
    }

    private func finish(id: Int? = nil, throwing error: Error) {
        guard let pending, id == nil || pending.id == id else { return }
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<Data, Error>? {
        defer { pending = nil }
        pending?.timeout.cancel()
        return pending?.continuation
    }

    private static func linkError(_ error: Error) -> PlugLinkError {
        switch (error as? CBATTError)?.code {
        case .insufficientAuthentication, .insufficientAuthorization, .insufficientEncryption, .writeNotPermitted, .readNotPermitted:
            .setupClosed
        default:
            .disconnected
        }
    }

    // MARK: From the central manager

    func didConnect() { finish(.connect) }
    func didFailToConnect(_ error: Error?) { finish(.connect, error: error ?? PlugLinkError.disconnected) }

    func didDisconnect() {
        characteristics = [:]
        if pending?.event == .disconnect { finish(.disconnect) } else { finish(throwing: PlugLinkError.disconnected) }
    }

    func bluetoothTurnedOff() {
        characteristics = [:]
        finish(throwing: PlugLinkError.bluetoothOff)
    }
}

extension BluetoothPlugChannel: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        finish(.services, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        finish(.characteristics, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        finish(.read(characteristic.uuid), characteristic.value ?? Data(), error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        finish(.write(characteristic.uuid), error: error)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        finish(.canWrite)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        if invalidatedServices.contains(where: { $0.uuid == Self.service }) { characteristics = [:] }
    }
}
