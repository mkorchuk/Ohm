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
        loadCallBudget()
        loadCredentials()
        loadDevices()
        loadHelpers()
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
        let transport = CountingTransport(URLSession.shared) { [weak self] in
            Task { @MainActor in self?.recordCall() }
        }
        self.client = TuyaClient(credentials: credentials, transport: transport)
        usageModels = [:]
    }

    // MARK: API call budget

    /// This device's monthly share of Tuya's API calls. Automatic refreshing slows when
    /// usage runs ahead of it (see `CallBudget`).
    private(set) var callBudget = CallBudget()
    private static let callBudgetKey = "tuyaCallBudget"

    /// How much to slow automatic polling right now; nil means don't poll automatically.
    func pollingStretch() -> Double? {
        callBudget.stretch(at: Date())
    }

    func setCallBudget(monthlyLimit: Int? = nil, resetDay: Int? = nil) {
        if let monthlyLimit { callBudget.monthlyLimit = monthlyLimit }
        if let resetDay { callBudget.changeResetDay(to: resetDay, at: Date()) }
        saveCallBudget()
    }

    private func recordCall() {
        callBudget.record(at: Date())
        saveCallBudget()
    }

    private func loadCallBudget() {
        guard let data = UserDefaults.standard.data(forKey: Self.callBudgetKey),
              let saved = try? JSONDecoder().decode(CallBudget.self, from: data)
        else { return }
        callBudget = saved
    }

    private func saveCallBudget() {
        if let data = try? JSONEncoder().encode(callBudget) {
            UserDefaults.standard.set(data, forKey: Self.callBudgetKey)
        }
    }

    // MARK: Usage history

    @ObservationIgnored private var usageModels: [String: UsageModel] = [:]

    /// One shared history per device, so the plug screen and the chart see the same data.
    func usage(for device: SmartDevice) -> UsageModel? {
        guard let client else { return nil }
        if let existing = usageModels[device.id] { return existing }
        let model = UsageModel(device: device, client: client) { [weak self] in self?.pollingStretch() ?? 1 }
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

    /// Why the last refresh failed, for the home screen and menu bar; nil once it works.
    private(set) var readingsError: String?

    /// Reads every device once. Returns the last error, for the caller's backoff.
    @discardableResult
    func refreshReadings() async -> Error? {
        guard let client else { return nil }
        var lastError: Error?
        for device in devices {
            do {
                let points = try await client.deviceStatus(device.id)
                readings[device.id] = PlugReading(dataPoints: points)
            } catch {
                lastError = error
            }
        }
        readingsError = lastError.map(PlugModel.describe)
        return lastError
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

    // MARK: PC helper (safe shutdown)

    /// Helper links by device ID. Keychain links win over the Debug dev file.
    private(set) var helpers: [String: PCHelperConfig] = [:]
    private var devHelper: (deviceID: String, config: PCHelperConfig)?

    /// The latest step of each running (or just finished) "Turn PC off".
    private(set) var shutdowns: [String: SafeShutdown.Step] = [:]
    @ObservationIgnored private var shutdownTasks: [String: Task<Void, Never>] = [:]

    /// A pairing link the app was opened with, waiting for the user to pick its plug.
    var pendingPairing: PCHelperConfig?

    func helper(for device: SmartDevice) -> PCHelperConfig? {
        helpers[device.id] ?? (devHelper?.deviceID == device.id ? devHelper?.config : nil)
    }

    func helperSource(for device: SmartDevice) -> CredentialSource {
        if helpers[device.id] != nil { return .keychain }
        return devHelper?.deviceID == device.id ? .devFile : .none
    }

    func setHelper(_ config: PCHelperConfig, for device: SmartDevice) throws {
        var updated = helpers
        updated[device.id] = config
        try PCHelperStore.save(updated)
        helpers = updated
    }

    func removeHelper(for device: SmartDevice) {
        var updated = helpers
        updated[device.id] = nil
        try? PCHelperStore.save(updated)
        helpers = updated
    }

    private func loadHelpers() {
        helpers = PCHelperStore.load()
        devHelper = PCHelperStore.loadDevHelper()
    }

    /// Safe shutdown needs a helper, plus a plug that switches and measures watts.
    func canShutDownSafely(_ device: SmartDevice) -> Bool {
        helper(for: device) != nil
            && device.capabilities.isSuperset(of: [.switchable, .metering])
    }

    func isShuttingDown(_ device: SmartDevice) -> Bool {
        guard let step = shutdowns[device.id] else { return false }
        return !step.isFinished
    }

    /// Asks Windows to shut down, waits for the watts to drop, then switches the plug off.
    /// Runs here rather than in a view, so leaving the screen doesn't stop it.
    func turnPCOff(_ device: SmartDevice) {
        guard let client, let config = helper(for: device), !isShuttingDown(device) else { return }
        let deviceID = device.id
        let helper = PCHelperClient(config: config)
        let dependencies = SafeShutdown.Dependencies(
            readPlug: { PlugReading(dataPoints: try await client.deviceStatus(deviceID)) },
            helperStatus: { try await helper.status() },
            requestShutdown: { try await helper.shutdown() },
            cutPower: { try await client.setSwitch(false, deviceID: deviceID) }
        )

        shutdowns[deviceID] = .checkingPlug
        shutdownTasks[deviceID] = Task {
            let background = BackgroundTime(name: "Safe PC shutdown") {
                // Out of background time: stop waiting. The plug stays on.
                self.shutdownTasks[deviceID]?.cancel()
            }
            defer { background.end() }

            let result = await SafeShutdown.run(dependencies) { step in
                await MainActor.run { self.shutdowns[deviceID] = step }
            }
            if result == .poweredOff || result == .alreadyOff {
                readings[deviceID]?.isOn = false
            }
            shutdownTasks[deviceID] = nil
        }
    }

    /// Stops waiting for the PC. Never cuts the plug.
    func cancelShutdown(_ device: SmartDevice) {
        shutdownTasks[device.id]?.cancel()
    }

    /// Hides a finished shutdown's result.
    func clearShutdown(_ device: SmartDevice) {
        guard !isShuttingDown(device) else { return }
        shutdowns[device.id] = nil
    }
}
