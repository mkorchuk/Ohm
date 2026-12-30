import Foundation

public enum PlugSetupError: Error, Equatable, Sendable {
    case notASupportedPlug
    case alreadyHasPassword
    case alreadyInHomeAssistant
    /// Home Assistant lists the plug but can't talk to it, so its saved login is from before a reset.
    case oldEntryInHomeAssistant
    /// The plug tried to join and was turned away: most likely a wrong password.
    case wifiRejected(ssid: String)
    case wifiTimedOut(ssid: String)
    case passwordNotSaved
    case passwordNotSet
    case homeAssistantCannotReachPlug(address: String)
    case homeAssistantPasswordRejected
    /// Home Assistant ended the setup, or asked something Ohm doesn't know. Holds its own code for it.
    case homeAssistantRefused(String)
    case notReadyInHomeAssistant

    /// The Wi-Fi name or password probably needs changing before trying again.
    public var isAboutWiFi: Bool {
        switch self {
        case .wifiRejected, .wifiTimedOut: true
        default: false
        }
    }
}

extension PlugSetupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notASupportedPlug:
            "This isn't a plug Ohm supports. It needs a Shelly plug of the second generation or newer."
        case .alreadyHasPassword:
            "This plug already has a password, so it isn't new. Factory reset it to set it up again."
        case .alreadyInHomeAssistant:
            "This plug already works in Home Assistant. Go back and add it from the list."
        case .oldEntryInHomeAssistant:
            "Home Assistant still has this plug from before and can't log in to it. Delete the plug there (Settings, Devices & services, Shelly), then try again."
        case .wifiRejected(let ssid):
            "The plug couldn't join “\(ssid)”. Check the password."
        case .wifiTimedOut(let ssid):
            "The plug didn't get onto “\(ssid)” in time. Check the password and that the network has 2.4 GHz, or move the plug closer to the router."
        case .passwordNotSaved:
            "Couldn't save the plug's password to the Keychain, so it wasn't set."
        case .passwordNotSet:
            "The plug didn't confirm its new password."
        case .homeAssistantCannotReachPlug(let address):
            "Home Assistant can't reach the plug at \(address). Both must be on the same home network."
        case .homeAssistantPasswordRejected:
            "The plug turned down the password Home Assistant used."
        case .homeAssistantRefused(let reason):
            "Home Assistant couldn't add the plug (\(reason))."
        case .notReadyInHomeAssistant:
            "Home Assistant added the plug but isn't connected to it yet. Try again in a moment."
        }
    }
}

/// Takes a factory-new Shelly plug from its box to Home Assistant.
///
/// The order matters: the plug gets its password over Bluetooth **before** Home Assistant hears of
/// it, so Home Assistant always logs in with it and the plug is never left open on the network.
///
/// After an error, call `run` again: finished steps aren't repeated. Cancelling is safe at any
/// point. Nothing here switches the plug.
public actor PlugSetup {
    public enum Step: Int, Sendable, CaseIterable, Comparable {
        case settings, wifi, password, homeAssistant, setupAccess

        public static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Plan: Sendable, Equatable {
        /// The plug's own name, which Home Assistant takes over.
        public var name: String
        public var wifi: WiFiCredentials
        public var plugPassword: String

        public init(name: String, wifi: WiFiCredentials, plugPassword: String) {
            self.name = name
            self.wifi = wifi
            self.plugPassword = plugPassword
        }
    }

    public struct Timing: Sendable {
        public var wifiTimeout: TimeInterval = 45
        public var homeAssistantTimeout: TimeInterval = 60
        public var pollInterval: Duration = .seconds(2)
        public var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        public var now: @Sendable () -> Date = { Date() }

        public init() {}
    }

    private let link: any PlugLink
    private let client: HomeAssistantClient
    private let savePassword: @Sendable (_ password: String, _ mac: String) async throws -> Void
    private let timing: Timing

    private var info: PlugInfo?
    private var timeZone: String?
    private var finished: Set<Step> = []
    /// Set once the password was saved, right before it's sent. From then on it can't change,
    /// because the plug may already have it.
    private var sentPassword: String?
    private var address: String?
    private var isAdded = false
    private var plug: DiscoveredPlug?

    /// - Parameter savePassword: must store the password for good. It runs before the plug gets it,
    ///   and if it throws, the plug doesn't.
    public init(
        link: any PlugLink, client: HomeAssistantClient, timing: Timing = Timing(),
        savePassword: @escaping @Sendable (_ password: String, _ mac: String) async throws -> Void
    ) {
        self.link = link
        self.client = client
        self.timing = timing
        self.savePassword = savePassword
    }

    /// Checks that this is a new plug and that Home Assistant is there to take it. Changes nothing.
    @discardableResult
    public func inspect() async throws -> PlugInfo {
        let server = try await client.serverInfo()
        let known = try await client.plugs()
        let info = try await link.deviceInfo()
        guard info.isSupportedPlug else { throw PlugSetupError.notASupportedPlug }
        if let entry = known.first(where: { $0.id == info.mac }) {
            throw entry.isAvailable ? PlugSetupError.alreadyInHomeAssistant : .oldEntryInHomeAssistant
        }
        guard !info.hasPassword else { throw PlugSetupError.alreadyHasPassword }
        timeZone = server.timeZone
        self.info = info
        return info
    }

    /// The Wi-Fi networks the plug can see, strongest first.
    public func networks() async throws -> [WiFiNetwork] {
        try await link.scanWiFi()
    }

    /// Does everything that's left to do, and returns the plug as Home Assistant knows it.
    /// - Parameter onStep: called when a step starts.
    public func run(_ plan: Plan, onStep: @Sendable (Step) async -> Void = { _ in }) async throws -> DiscoveredPlug {
        let info = if let known = self.info { known } else { try await inspect() }
        for step in Step.allCases where !finished.contains(step) {
            try Task.checkCancellation()
            await onStep(step)
            switch step {
            case .settings: try await applySettings(name: plan.name)
            case .wifi: try await join(plan.wifi)
            case .password: try await protect(info, with: plan.plugPassword)
            case .homeAssistant: try await addToHomeAssistant(info)
            case .setupAccess: try await closeSetupAccess()
            }
            finished.insert(step)
        }
        guard let plug else { throw PlugSetupError.notReadyInHomeAssistant }
        return plug
    }

    // MARK: Steps

    private func applySettings(name: String) async throws {
        try await link.configure("Sys", [
            "device": ["name": .string(name)],
            "location": ["tz": timeZone.map { .string($0) } ?? .null],
        ])
        try await link.configure("Cloud", ["enable": false])
        // After a power cut the plug goes back to how it was, so a PC on it isn't left without power.
        try await link.configure("Switch", ["initial_state": "restore_last"], id: 0)
    }

    private func join(_ wifi: WiFiCredentials) async throws {
        try await link.joinWiFi(wifi)
        let deadline = timing.now().addingTimeInterval(timing.wifiTimeout)
        var isJoining = false
        var rejections = 0
        var linkError: Error?
        while timing.now() < deadline {
            try await timing.sleep(timing.pollInterval)
            do {
                let status = try await link.wifiStatus()
                linkError = nil
                switch status.state {
                case "got ip":
                    // Right after a retry this can still be the network it was on before.
                    if let address = status.address, status.ssid == nil || status.ssid == wifi.ssid {
                        self.address = address
                        return
                    }
                case "disconnected":
                    // Seen twice, because one short drop while joining is normal.
                    if isJoining { rejections += 1 }
                    if rejections >= 2 { throw PlugSetupError.wifiRejected(ssid: wifi.ssid) }
                default:
                    isJoining = true
                }
            } catch let error as PlugLinkError {
                // Bluetooth shares the radio with Wi-Fi and may drop while the plug joins.
                linkError = error
            }
        }
        throw linkError ?? PlugSetupError.wifiTimedOut(ssid: wifi.ssid)
    }

    private func protect(_ info: PlugInfo, with password: String) async throws {
        if sentPassword == nil {
            // Someone else may have set one since the check.
            guard try await !link.deviceInfo().hasPassword else { throw PlugSetupError.alreadyHasPassword }
            do {
                try await savePassword(password, info.mac)
            } catch {
                throw PlugSetupError.passwordNotSaved
            }
            sentPassword = password
        } else if try await link.deviceInfo().hasPassword {
            return // The last try worked, only its answer got lost.
        }
        try await link.setPassword(sentPassword ?? password, plugID: info.id)
        guard try await link.deviceInfo().hasPassword else { throw PlugSetupError.passwordNotSet }
    }

    private func addToHomeAssistant(_ info: PlugInfo) async throws {
        guard let address, let sentPassword else { throw PlugSetupError.passwordNotSet }
        await link.close() // Everything else goes through Home Assistant.
        var wasThere = false
        if !isAdded {
            let pairing = HomeAssistantPairing(client: client, sleep: timing.sleep)
            let outcome = try await pairing.add(host: address, password: sentPassword)
            isAdded = outcome == .added
            wasThere = outcome == .alreadyThere
        }

        let deadline = timing.now().addingTimeInterval(timing.homeAssistantTimeout)
        var isListed = false
        while true {
            if let found = try await client.plugs().first(where: { $0.id == info.mac }) {
                isListed = true
                if found.isAvailable {
                    plug = found
                    return
                }
            }
            guard timing.now() < deadline else { break }
            try await timing.sleep(timing.pollInterval)
        }
        throw wasThere && isListed ? PlugSetupError.oldEntryInHomeAssistant : .notReadyInHomeAssistant
    }

    /// The plug's own open Wi-Fi network and its control over Bluetooth are only for setup.
    /// Firmware doesn't always turn them off by itself.
    private func closeSetupAccess() async throws {
        guard let plug else { throw PlugSetupError.notReadyInHomeAssistant }
        let plugThere = ShellyPlug(client: client, deviceID: plug.homeAssistantID)
        try await plugThere.run("BLE.SetConfig", ["config": ["rpc": ["enable": false]]])
        try await plugThere.run("WiFi.SetConfig", ["config": ["ap": ["enable": false]]])
    }
}
