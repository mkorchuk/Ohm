import Foundation
import Observation
import OhmKit

/// App-wide state: credentials, the Tuya client, and the devices shown on the home screen.
@Observable
final class AppModel {
    private(set) var credentials: TuyaCredentials?
    private(set) var credentialSource: CredentialSource = .none
    private(set) var client: TuyaClient?
    private(set) var devices: [SmartDevice] = []

    private static let devicesKey = "savedDevices"

    init() {
        loadCredentials()
        loadDevices()
    }

    var isConfigured: Bool { client != nil }

    // MARK: Credentials

    func loadCredentials() {
        if let stored = CredentialStore.load() {
            use(stored, source: .keychain)
        } else if let dev = CredentialStore.loadDevSecrets() {
            use(dev, source: .devFile)
        } else {
            credentials = nil
            client = nil
            credentialSource = .none
        }
    }

    func saveCredentials(_ credentials: TuyaCredentials) throws {
        try CredentialStore.save(credentials)
        use(credentials, source: .keychain)
    }

    func forgetCredentials() {
        CredentialStore.delete()
        loadCredentials()
    }

    private func use(_ credentials: TuyaCredentials, source: CredentialSource) {
        self.credentials = credentials
        self.credentialSource = source
        self.client = TuyaClient(credentials: credentials)
        usageModels = [:]
    }

    // MARK: Usage history

    @ObservationIgnored private var usageModels: [String: UsageModel] = [:]

    /// One shared history per device, so the plug screen and the chart see the same data.
    func usage(for device: SmartDevice) -> UsageModel? {
        guard let client else { return nil }
        if let existing = usageModels[device.id] { return existing }
        let model = UsageModel(device: device, client: client)
        usageModels[device.id] = model
        return model
    }

    // MARK: Live readings (home screen)

    private(set) var readings: [String: PlugReading] = [:]

    /// Combined draw of all metering devices, or nil before the first reading.
    var totalWatts: Double? {
        let watts = devices.compactMap { readings[$0.id]?.powerWatts }
        return watts.isEmpty ? nil : watts.reduce(0, +)
    }

    func refreshReadings() async {
        guard let client else { return }
        for device in devices {
            if let points = try? await client.deviceStatus(device.id) {
                readings[device.id] = PlugReading(dataPoints: points)
            }
        }
    }

    func setPower(_ isOn: Bool, for device: SmartDevice) async throws {
        guard let client else { return }
        try await client.setSwitch(isOn, deviceID: device.id)
        readings[device.id]?.isOn = isOn
    }

    // MARK: Devices

    /// Devices in the linked Smart Life account that aren't on the home screen yet.
    func availableDevices() async throws -> [TuyaDeviceInfo] {
        guard let client else { return [] }
        let added = Set(devices.map(\.id))
        return try await client.linkedDevices().filter { !added.contains($0.id) }
    }

    func addDevice(_ info: TuyaDeviceInfo) async throws {
        guard let client else { return }
        let spec = try? await client.specification(info.id)
        devices.append(SmartDevice(info: info, specification: spec))
        saveDevices()
    }

    func removeDevices(at offsets: IndexSet) {
        devices.remove(atOffsets: offsets)
        saveDevices()
    }

    private func loadDevices() {
        guard let data = UserDefaults.standard.data(forKey: Self.devicesKey),
              let saved = try? JSONDecoder().decode([SmartDevice].self, from: data)
        else { return }
        devices = saved
    }

    private func saveDevices() {
        if let data = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(data, forKey: Self.devicesKey)
        }
    }
}
