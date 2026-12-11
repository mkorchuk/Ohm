import Foundation
import Observation
import OhmKit

/// Live state for one plug screen: polls the plug while visible.
@Observable
final class PlugModel {
    let device: SmartDevice
    private let client: TuyaClient

    private(set) var reading: PlugReading?
    private(set) var specification: TuyaSpecification?
    private(set) var lastError: String?
    private(set) var isSending = false
    private(set) var lastUpdated: Date?

    static let pollInterval: Duration = .seconds(3)

    init(device: SmartDevice, client: TuyaClient) {
        self.device = device
        self.client = client
    }

    var computerState: ComputerPowerState {
        reading.map { ComputerPowerState(reading: $0) } ?? .unknown
    }

    /// Runs until the calling task is cancelled (i.e. the screen disappears).
    func poll() async {
        if specification == nil {
            specification = try? await client.specification(device.id)
        }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    func refresh() async {
        do {
            let points = try await client.deviceStatus(device.id)
            reading = PlugReading(dataPoints: points, specification: specification)
            lastUpdated = Date()
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setPower(_ isOn: Bool) async {
        isSending = true
        defer { isSending = false }
        do {
            try await client.setSwitch(isOn, deviceID: device.id)
            reading?.isOn = isOn
            try? await Task.sleep(for: .milliseconds(800))
            await refresh()
        } catch {
            lastError = Self.describe(error)
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case TuyaError.api(let code, let message): "Tuya error \(code): \(message)"
        case TuyaError.http(let status): "HTTP \(status)"
        case TuyaError.commandRejected: "The plug rejected the command."
        case let error as URLError: error.localizedDescription
        default: error.localizedDescription
        }
    }
}
