import Foundation
import Observation
import OhmKit

/// App-wide state: the Home Assistant connection and the devices shown on the home screen.
@Observable
final class AppModel {
    private(set) var connection: HomeAssistantConfig?
    private(set) var connectionSource: CredentialSource = .none
    private(set) var client: HomeAssistantClient?
    private(set) var devices: [SmartDevice] = []

    private static let devicesKey = "devices"
    private static let timeZoneKey = "homeTimeZone"

    init() {
        LegacyCleanup.runIfNeeded()
        loadDevices()
        loadHelpers()
        loadConnection()
    }

    var isConfigured: Bool { client != nil }

    // MARK: Connection

    func loadConnection() {
        if let stored = HomeAssistantStore.load() {
            use(stored, source: .keychain)
        } else if let dev = HomeAssistantStore.loadDevConfig() {
            use(dev, source: .devFile)
        } else {
            connection = nil
            client = nil
            connectionSource = .none
            dropUsageModels()
            readings = [:]
        }
    }

    func saveConnection(_ config: HomeAssistantConfig) throws {
        try HomeAssistantStore.save(config)
        use(config, source: .keychain)
    }

    /// Picks up what another device saved through iCloud: a connection, or a link to a PC. Only ever
    /// adopts; a Keychain that can't be read right now looks empty, and mustn't disconnect anything.
    func syncFromKeychain() {
        if let stored = HomeAssistantStore.load(), stored != connection { use(stored, source: .keychain) }
        if let stored = try? PCHelperStore.load(), !stored.isEmpty, stored != helpers { helpers = stored }
    }

    func forgetConnection() {
        HomeAssistantStore.delete()
        loadConnection()
    }

    private func use(_ config: HomeAssistantConfig, source: CredentialSource) {
        let client = HomeAssistantClient(config: config)
        connection = config
        connectionSource = source
        self.client = client
        dropUsageModels()
        Task { await syncWithHomeAssistant() }
    }

    /// Home Assistant's time zone: its days and months are the ones charts use.
    private(set) var homeTimeZone = UserDefaults.standard.string(forKey: timeZoneKey).flatMap(TimeZone.init(identifier:)) ?? .current

    /// Picks up the time zone, and plugs whose Home Assistant ID or sensors changed.
    /// Fails quietly: the saved values keep working, and polling reports a lost connection.
    func syncWithHomeAssistant() async {
        guard let client else { return }
        if let info = try? await client.serverInfo(), let zone = TimeZone(identifier: info.timeZone) {
            UserDefaults.standard.set(zone.identifier, forKey: Self.timeZoneKey)
            if zone != homeTimeZone {
                homeTimeZone = zone
                dropUsageModels()
            }
        }
        guard let plugs = try? await client.plugs() else { return }
        var updated = devices
        for plug in plugs {
            guard let index = updated.firstIndex(where: { $0.id == plug.id }) else { continue }
            updated[index].update(from: plug)
        }
        guard updated != devices else { return }
        devices = updated
        dropUsageModels()
        saveDevices()
    }

    // MARK: Usage history

    @ObservationIgnored private var usageModels: [String: UsageModel] = [:]

    /// One shared history per device, so the plug screen and the chart see the same data.
    func usage(for device: SmartDevice) -> UsageModel? {
        // Read all of these first, so that screens notice when the model is replaced. The caller's
        // device may be older than ours and name sensors that are gone.
        let device = self.device(device.id) ?? device, zone = homeTimeZone
        guard let client else { return nil }
        if let existing = usageModels[device.id] { return existing }
        let model = UsageModel(device: device, client: client, timeZone: zone)
        usageModels[device.id] = model
        return model
    }

    private func dropUsageModels() {
        usageModels.values.forEach { $0.stop() }
        usageModels = [:]
    }

    // MARK: Live readings (home screen)

    /// The latest reading of each plug. A plug that couldn't be read has none, so a stale
    /// one never decides whether switching off is safe.
    private(set) var readings: [String: PlugReading] = [:]
    /// Plugs that didn't answer Home Assistant at the last try.
    private(set) var offline: Set<String> = []

    func isOnline(_ device: SmartDevice) -> Bool { !offline.contains(device.id) }

    /// Combined draw of all metering devices, or nil before the first reading.
    var totalWatts: Double? {
        let watts = devices.compactMap { readings[$0.id]?.powerWatts }
        return watts.isEmpty ? nil : watts.reduce(0, +)
    }

    /// Why the last refresh failed, for the home screen and menu bar; nil once it works.
    private(set) var readingsError: Problem?

    /// Reads every device once. Returns the last error, for the caller's backoff.
    @discardableResult
    func refreshReadings() async -> Error? {
        guard let client else { return nil }
        var lastError: Error?
        for device in devices {
            do {
                note(try await ShellyPlug(client: client, deviceID: device.homeAssistantID).reading(), for: device)
            } catch {
                if error is CancellationError { return nil }
                note(error, for: device)
                // One plug being unplugged isn't a connection problem: its row says "Offline".
                if (error as? HomeAssistantError)?.isAboutThePlug != true { lastError = error }
            }
        }
        readingsError = lastError.map { Problem($0) }
        return lastError
    }

    /// Records a reading made elsewhere (the plug's own screen), so every screen agrees.
    func note(_ reading: PlugReading, for device: SmartDevice) {
        readings[device.id] = reading
        offline.remove(device.id)
    }

    func note(_ error: Error, for device: SmartDevice) {
        readings[device.id] = nil
        if (error as? HomeAssistantError)?.isAboutThePlug == true { offline.insert(device.id) }
    }

    /// Switches a plug. Switching off a PC's plug reads it first, whatever the screen shows.
    /// - Parameter confirmed: the user chose to cut the power of a running PC.
    /// - Returns: false if nothing was switched because the PC may be running. Ask the user then.
    func setPower(_ isOn: Bool, for device: SmartDevice, confirmed: Bool = false) async throws -> Bool {
        guard let client else { return true }
        let device = self.device(device.id) ?? device // The caller's may be from before an edit.
        let plug = ShellyPlug(client: client, deviceID: device.homeAssistantID)
        if isOn || confirmed {
            try await plug.setSwitch(isOn)
        } else if let running = try await plug.switchOff(device) {
            note(running, for: device)
            return false
        }
        readings[device.id]?.isOn = isOn
        readings[device.id]?.powerWatts = isOn ? nil : 0 // Unknown until it's read again.
        if isOn {
            try? await Task.sleep(for: .milliseconds(800)) // Let the wattage settle.
            if let fresh = try? await plug.reading() { note(fresh, for: device) }
        }
        return true
    }

    // MARK: Devices

    func device(_ id: SmartDevice.ID) -> SmartDevice? { devices.first { $0.id == id } }

    /// Plugs in Home Assistant that aren't on the home screen yet.
    func availablePlugs() async throws -> [DiscoveredPlug] {
        guard let client else { return [] }
        let added = Set(devices.map(\.id))
        return try await client.plugs().filter { !added.contains($0.id) }
    }

    func add(_ plug: DiscoveredPlug, name: String, powersPC: Bool) {
        devices.removeAll { $0.id == plug.id }
        devices.append(SmartDevice(plug: plug, name: name, powersPC: powersPC))
        dropUsageModels() // It may have been here before, with other sensors.
        saveDevices()
    }

    func edit(_ device: SmartDevice, name: String, powersPC: Bool) {
        guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
        devices[index].name = name
        devices[index].powersPC = powersPC
        saveDevices()
    }

    func remove(_ device: SmartDevice) {
        devices.removeAll { $0.id == device.id }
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
        var updated = try PCHelperStore.load()
        updated[device.id] = config
        try PCHelperStore.save(updated)
        helpers = updated
    }

    func removeHelper(for device: SmartDevice) {
        guard var updated = try? PCHelperStore.load() else { return }
        updated[device.id] = nil
        try? PCHelperStore.save(updated)
        helpers = updated
    }

    /// Links made before Ohm used Home Assistant. They name a plug that no longer exists here, so the
    /// user picks the plug they belong to now (`PCLinkView`).
    var unassignedHelpers: [PCHelperConfig] {
        helpers.filter { !Self.isPlugID($0.key) }.values.sorted { $0.host < $1.host }
    }

    /// Links `device` to an unassigned helper, which is then assigned.
    func assign(_ config: PCHelperConfig, to device: SmartDevice) throws {
        var updated = try PCHelperStore.load().filter { Self.isPlugID($0.key) || $0.value != config }
        updated[device.id] = config
        try PCHelperStore.save(updated)
        helpers = updated
    }

    private static func isPlugID(_ id: String) -> Bool { id.count == 12 && id.allSatisfy(\.isHexDigit) }

    private func loadHelpers() {
        helpers = (try? PCHelperStore.load()) ?? [:]
        devHelper = PCHelperStore.loadDevHelper()
    }

    /// Safe shutdown needs a helper, plus a PC's plug that switches and measures watts.
    func canShutDownSafely(_ device: SmartDevice) -> Bool {
        device.powersPC
            && helper(for: device) != nil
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
        let plug = ShellyPlug(client: client, deviceID: device.homeAssistantID)
        let helper = PCHelperClient(config: config)
        let dependencies = SafeShutdown.Dependencies(
            readPlug: { try await plug.reading() },
            helperStatus: { try await helper.status() },
            requestShutdown: { try await helper.shutdown() },
            cutPower: { try await plug.setSwitch(false) }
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
