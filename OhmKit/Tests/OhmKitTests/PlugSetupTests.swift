import Foundation
import Synchronization
import Testing
@testable import OhmKit

/// What happened, in order, over Bluetooth and in Home Assistant.
private final class Log: Sendable {
    private let entries = Mutex<[String]>([])
    var all: [String] { entries.withLock { $0 } }
    func add(_ entry: String) { entries.withLock { $0.append(entry) } }
}

/// A plug that answers by method from queued results (the last one repeats).
private actor FakeLink: PlugLink {
    enum Answer: Sendable { case ok(JSONValue), fail(PlugLinkError) }

    private var answers: [String: [Answer]]
    private(set) var calls: [(method: String, params: [String: JSONValue]?)] = []
    private let log: Log

    init(_ answers: [String: [Answer]], log: Log) {
        self.answers = answers
        self.log = log
    }

    func call(_ method: String, params: [String: JSONValue]?, timeout: Duration) async throws -> JSONValue {
        calls.append((method, params))
        log.add(method)
        var queue = answers[method] ?? [.ok(.null)]
        let answer = queue[0]
        if queue.count > 1 { queue.removeFirst() }
        answers[method] = queue
        switch answer {
        case .ok(let json): return json
        case .fail(let error): throw error
        }
    }

    func close() async { log.add("close") }
    func params(of method: String) -> [[String: JSONValue]?] { calls.filter { $0.method == method }.map(\.params) }
}

private struct LoggingTransport: HTTPTransport {
    let base: MockTransport
    let log: Log

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url!.path
        if path.contains("flow") || path == Fixtures.commandPath { log.add("HA \(request.httpMethod!) \(path.split(separator: "/").last!)") }
        return try await base.send(request)
    }
}

/// A plug, a Home Assistant and a clock that only moves when the setup sleeps.
private struct Rig {
    static let password = "correct-horse-9"
    static let plugID = "shellyplugmg3-aabbcc001122"
    static let flow = "/api/config/config_entries/flow"

    static func info(password: Bool = false, model: String = "S3PL-30110EU", id: String = plugID, gen: Int = 3) -> FakeLink.Answer {
        .ok(["id": .string(id), "mac": .string(Fixtures.mac), "model": .string(model), "gen": .int(gen), "auth_en": .bool(password)])
    }

    static func wifi(_ state: String, ip: String? = nil, ssid: String? = nil) -> FakeLink.Answer {
        .ok(["status": .string(state), "sta_ip": ip.map { .string($0) } ?? .null, "ssid": ssid.map { .string($0) } ?? .null])
    }

    static let gotIP = wifi("got ip", ip: "192.0.2.7", ssid: "Home")

    static func form(_ step: String, error: String? = nil, fields: [String] = []) -> String {
        let errors = error.map { #"{"base":"\#($0)"}"# } ?? "{}"
        let schema = fields.map { #"{"name":"\#($0)","required":true}"# }.joined(separator: ",")
        return #"{"type":"form","flow_id":"f1","step_id":"\#(step)","data_schema":[\#(schema)],"errors":\#(errors)}"#
    }

    static let added = #"{"type":"create_entry","flow_id":"f1","title":"x","result":{}}"#
    static func abort(_ reason: String) -> String { #"{"type":"abort","flow_id":"f1","reason":"\#(reason)"}"# }

    static func listed(state: String = "on") -> String {
        #"[{"entity":"switch.a","state":"\#(state)","deviceClass":null,"device":"d1","name":"Desk","model":"Shelly Plug M Gen3","modelID":"S3PL-30110EU","identifiers":[["shelly","\#(Fixtures.mac)"]]}]"#
    }

    let log = Log()
    let link: FakeLink
    let transport: MockTransport
    let setup: PlugSetup

    init(
        link answers: [String: [FakeLink.Answer]] = [:],
        start: [String] = [form("user_manual")],
        answers flow: [String] = [form("credentials"), added],
        plugs: [String] = ["[]", listed()],
        command: MockTransport.Reply = .init(json: Fixtures.answer(#"{"restart_required":false}"#)),
        saveFails: Bool = false
    ) {
        let defaults: [String: [FakeLink.Answer]] = [
            "Shelly.GetDeviceInfo": [Self.info(), Self.info(), Self.info(password: true)],
            "WiFi.GetStatus": [Self.wifi("disconnected"), Self.wifi("connecting"), Self.gotIP],
        ]
        link = FakeLink(defaults.merging(answers) { $1 }, log: log)
        transport = MockTransport([
            "/api/config": [.init(json: #"{"version":"2026.12.4","time_zone":"Europe/Warsaw"}"#)],
            "/api/template": plugs.map { .init(json: $0) },
            Self.flow: start.map { .init(json: $0) },
            Self.flow + "/f1": flow.map { .init(json: $0) },
            Fixtures.commandPath: [command],
        ])
        let clock = TestClock(Fixtures.start)
        var timing = PlugSetup.Timing()
        timing.now = { clock.now() }
        timing.sleep = { clock.advance(by: TimeInterval($0.components.seconds)) }
        setup = PlugSetup(
            link: link,
            client: HomeAssistantClient(config: Fixtures.config, transport: LoggingTransport(base: transport, log: log)),
            timing: timing
        ) { [log] password, mac in
            log.add("save \(mac)")
            #expect(password == Self.password)
            if saveFails { throw CocoaError(.fileWriteUnknown) }
        }
    }

    static func plan(ssid: String = "Home", wifiPassword: String? = "wifi secret") -> PlugSetup.Plan {
        .init(name: "Desk", wifi: .init(ssid: ssid, password: wifiPassword), plugPassword: password)
    }

    @discardableResult func run(_ plan: PlugSetup.Plan = plan()) async throws -> DiscoveredPlug {
        try await setup.run(plan) { [log] in log.add("- \($0)") }
    }

    /// The answers sent to Home Assistant's forms.
    func flowInputs() async -> [JSONValue?] {
        await transport.requests.filter { $0.url!.path == Self.flow + "/f1" && $0.httpMethod == "POST" }.map(\.json)
    }
}

@Suite struct PlugSetupTests {
    @Test func doesEverythingInOrder() async throws {
        let rig = Rig()
        try await rig.setup.inspect()
        let plug = try await rig.run()
        #expect(plug.id == "aabbcc001122" && plug.homeAssistantID == "d1")
        #expect(rig.log.all == [
            "Shelly.GetDeviceInfo",
            "- settings", "Sys.SetConfig", "Cloud.SetConfig", "Switch.SetConfig",
            "- wifi", "WiFi.SetConfig", "WiFi.GetStatus", "WiFi.GetStatus", "WiFi.GetStatus",
            "- password", "Shelly.GetDeviceInfo", "save aabbcc001122", "Shelly.SetAuth", "Shelly.GetDeviceInfo",
            "- homeAssistant", "close", "HA POST flow", "HA POST f1", "HA POST f1",
            "- setupAccess", "HA POST command", "HA POST command",
        ])
    }

    @Test func sendsTheRightSettings() async throws {
        let rig = Rig()
        try await rig.run()
        #expect(await rig.link.params(of: "Sys.SetConfig") == [["config": ["device": ["name": "Desk"], "location": ["tz": "Europe/Warsaw"]]]])
        #expect(await rig.link.params(of: "Cloud.SetConfig") == [["config": ["enable": false]]])
        #expect(await rig.link.params(of: "Switch.SetConfig") == [["id": 0, "config": ["initial_state": "restore_last"]]])
        #expect(await rig.link.params(of: "WiFi.SetConfig") == [["config": ["sta": ["ssid": "Home", "pass": "wifi secret", "enable": true]]]])
        // printf 'admin:shellyplugmg3-aabbcc001122:correct-horse-9' | shasum -a 256
        #expect(await rig.link.params(of: "Shelly.SetAuth") == [[
            "user": "admin", "realm": .string(Rig.plugID),
            "ha1": "ac95417bbe3d0624995843f7443d9d0e548142e658d327ac48da3b38fad90041",
        ]])
        #expect(await rig.flowInputs() == [["host": "192.0.2.7", "port": 80], ["password": .string(Rig.password)]])
        #expect(await rig.transport.requests.suffix(2).map(\.json) == [
            ["device_id": "d1", "command": "BLE.SetConfig", "params": ["config": ["rpc": ["enable": false]]]],
            ["device_id": "d1", "command": "WiFi.SetConfig", "params": ["config": ["ap": ["enable": false]]]],
        ])
        // Nothing may switch the plug.
        #expect(!rig.log.all.contains("Switch.Set"))
    }

    @Test func openNetworksHaveNoPassword() async throws {
        let rig = Rig()
        try await rig.run(Rig.plan(wifiPassword: ""))
        #expect(await rig.link.params(of: "WiFi.SetConfig") == [["config": ["sta": ["ssid": "Home", "pass": nil, "enable": true]]]])
    }

    // MARK: Which plugs

    @Test func refusesTheWrongPlugs() async {
        await #expect(throws: PlugSetupError.alreadyHasPassword) {
            try await Rig(link: ["Shelly.GetDeviceInfo": [Rig.info(password: true)]]).setup.inspect()
        }
        for info in [Rig.info(model: "S3SW-001X8EU", id: "shelly1minig3-aabbcc001122"), Rig.info(model: "SHPLG-S", gen: 1)] {
            await #expect(throws: PlugSetupError.notASupportedPlug) {
                try await Rig(link: ["Shelly.GetDeviceInfo": [info]]).setup.inspect()
            }
        }
        await #expect(throws: PlugSetupError.alreadyInHomeAssistant) { try await Rig(plugs: [Rig.listed()]).setup.inspect() }
        await #expect(throws: PlugSetupError.oldEntryInHomeAssistant) {
            try await Rig(plugs: [Rig.listed(state: "unavailable")]).setup.inspect()
        }
        await #expect(throws: PlugLinkError.badResponse) {
            try await Rig(link: ["Shelly.GetDeviceInfo": [.ok(["id": "x"])]]).setup.inspect()
        }
    }

    @Test(arguments: [("S4PL-00116US", "shellyplugusg4-aabbcc001122"), ("S3PL-20112EU", "shellyoutdoorsg3-aabbcc001122"), ("SNPL-00112EU", "shellyplusplugs-aabbcc001122")])
    func acceptsPlugs(model: String, id: String) {
        #expect(PlugInfo(id: id, mac: "aabbcc001122", model: model, generation: 2, hasPassword: false).isSupportedPlug)
    }

    @Test func listsNetworks() async throws {
        let rig = Rig(link: ["WiFi.Scan": [.ok(["results": [
            ["ssid": "Weak", "auth": 3, "rssi": -80], ["ssid": nil, "auth": 3, "rssi": -30], ["ssid": "Home", "auth": 4, "rssi": -70],
            ["ssid": "Home", "auth": 4, "rssi": -40], ["ssid": "Cafe", "auth": 0, "rssi": -60], ["ssid": "Office", "auth": 5, "rssi": -61],
        ]])]])
        let networks = try await rig.setup.networks()
        #expect(networks.map(\.ssid) == ["Home", "Cafe", "Office", "Weak"])
        #expect(networks[0].rssi == -40 && !networks[0].isOpen && networks[1].isOpen && !networks[2].isSupported)
    }

    // MARK: Wi-Fi

    @Test func wrongWiFiPasswordThenTheRightOne() async throws {
        let rig = Rig(link: ["WiFi.GetStatus": [
            Rig.wifi("connecting"), Rig.wifi("disconnected"), Rig.wifi("connecting"), Rig.wifi("disconnected"), Rig.gotIP,
        ]])
        await #expect(throws: PlugSetupError.wifiRejected(ssid: "Home")) { try await rig.run(Rig.plan(wifiPassword: "wrong")) }
        #expect(PlugSetupError.wifiRejected(ssid: "Home").isAboutWiFi)
        #expect(!rig.log.all.contains("Shelly.SetAuth") && !rig.log.all.contains("HA POST flow"))
        try await rig.run()
        #expect(rig.log.all.filter { $0 == "Sys.SetConfig" }.count == 1)
        #expect(rig.log.all.filter { $0 == "WiFi.SetConfig" }.count == 2)
    }

    @Test func givesUpWaitingForAnAddress() async throws {
        for state in ["disconnected", "connected"] {
            let rig = Rig(link: ["WiFi.GetStatus": [Rig.wifi(state)]])
            await #expect(throws: PlugSetupError.wifiTimedOut(ssid: "Home")) { try await rig.run() }
            #expect(rig.log.all.filter { $0 == "WiFi.GetStatus" }.count == 23) // 45 s, every 2 s.
            #expect(!rig.log.all.contains("save aabbcc001122"))
        }
    }

    @Test func aBluetoothDropWhileJoiningIsFine() async throws {
        try await Rig(link: ["WiFi.GetStatus": [.fail(.disconnected), .fail(.timedOut), Rig.gotIP]]).run()
        await #expect(throws: PlugLinkError.disconnected) {
            try await Rig(link: ["WiFi.GetStatus": [.fail(.disconnected)]]).run()
        }
    }

    @Test func ignoresTheAddressOfThePreviousNetwork() async throws {
        let rig = Rig(link: ["WiFi.GetStatus": [Rig.wifi("got ip", ip: "192.0.2.99", ssid: "Old"), Rig.gotIP]])
        try await rig.run()
        #expect(await rig.flowInputs().first == ["host": "192.0.2.7", "port": 80])
    }

    // MARK: Password

    @Test func withoutASavedPasswordNothingIsSent() async {
        let rig = Rig(saveFails: true)
        await #expect(throws: PlugSetupError.passwordNotSaved) { try await rig.run() }
        #expect(!rig.log.all.contains("Shelly.SetAuth") && !rig.log.all.contains("HA POST flow"))
    }

    @Test func homeAssistantWaitsForTheConfirmedPassword() async throws {
        let rig = Rig(link: ["Shelly.GetDeviceInfo": [Rig.info(), Rig.info(), Rig.info(), Rig.info(password: true)]])
        await #expect(throws: PlugSetupError.passwordNotSet) { try await rig.run() }
        #expect(!rig.log.all.contains("HA POST flow"))
        // The retry sees that the password did arrive.
        try await rig.run()
        #expect(rig.log.all.filter { $0 == "Shelly.SetAuth" }.count == 1)
        #expect(rig.log.all.filter { $0.hasPrefix("save") }.count == 1)
    }

    @Test func aRetryKeepsTheFirstPassword() async throws {
        let rig = Rig(link: [
            "Shelly.SetAuth": [.fail(.timedOut), .ok(.null)],
            "Shelly.GetDeviceInfo": [Rig.info(), Rig.info(), Rig.info(), Rig.info(password: true)],
        ])
        await #expect(throws: PlugLinkError.timedOut) { try await rig.run() }
        var plan = Rig.plan()
        plan.plugPassword = "something-else"
        try await rig.run(plan)
        let digests = await rig.link.params(of: "Shelly.SetAuth").map { $0?["ha1"] }
        #expect(digests.count == 2 && digests[0] == digests[1])
        #expect(await rig.flowInputs().last == ["password": .string(Rig.password)])
    }

    @Test func suggestedPasswordsAreAcceptable() {
        let passwords = Set((0..<100).map { _ in PlugPassword.suggested() })
        #expect(passwords.count == 100 && passwords.allSatisfy { PlugPassword.isAcceptable($0) && $0.count == 23 })
        for bad in ["short", "has a space", "zażółćgęślą", String(repeating: "x", count: 65)] { #expect(!PlugPassword.isAcceptable(bad)) }
    }

    // MARK: Home Assistant

    @Test func picksManualEntryFromTheList() async throws {
        let rig = Rig(start: [Rig.form("user", fields: ["device"])], answers: [Rig.form("user_manual", fields: ["host", "port"]), Rig.form("credentials"), Rig.added])
        try await rig.run()
        #expect(await rig.flowInputs() == [["device": "manual"], ["host": "192.0.2.7", "port": 80], ["password": .string(Rig.password)]])
    }

    @Test func olderFormAsksForTheAddressFirst() async throws {
        let rig = Rig(start: [Rig.form("user", fields: ["host", "port"])])
        try await rig.run()
        #expect(await rig.flowInputs().first == ["host": "192.0.2.7", "port": 80])
    }

    @Test func alreadyConfiguredIsFine() async throws {
        #expect(try await Rig(answers: [Rig.abort("already_configured")]).run().id == "aabbcc001122")
    }

    @Test func alreadyConfiguredWithAnOldLogin() async {
        let rig = Rig(answers: [Rig.abort("already_configured")], plugs: ["[]", Rig.listed(state: "unavailable")])
        await #expect(throws: PlugSetupError.oldEntryInHomeAssistant) { try await rig.run() }
    }

    @Test func wrongPasswordInHomeAssistantCancelsAndRetries() async throws {
        // The third answer goes to the cancellation.
        let rig = Rig(answers: [Rig.form("credentials"), Rig.form("credentials", error: "invalid_auth"), "{}", Rig.form("credentials"), Rig.added])
        await #expect(throws: PlugSetupError.homeAssistantPasswordRejected) { try await rig.run() }
        #expect(rig.log.all.last == "HA DELETE f1")
        try await rig.run()
        #expect(rig.log.all.filter { $0 == "Shelly.SetAuth" }.count == 1)
        #expect(rig.log.all.filter { $0 == "WiFi.SetConfig" }.count == 1)
    }

    @Test func triesAgainWhileThePlugIsStillJoining() async throws {
        let unreachable = Rig.form("user_manual", error: "cannot_connect")
        try await Rig(answers: [unreachable, unreachable, Rig.form("credentials"), Rig.added]).run()

        let rig = Rig(answers: [unreachable])
        await #expect(throws: PlugSetupError.homeAssistantCannotReachPlug(address: "192.0.2.7")) { try await rig.run() }
        #expect(await rig.flowInputs().count == 4)
        #expect(rig.log.all.last == "HA DELETE f1")
    }

    @Test(arguments: [
        (Rig.abort("unsupported_device"), "unsupported_device"), (Rig.form("user_manual", error: "unknown"), "unknown"),
        (Rig.form("something_new"), "something_new"), (#"{"type":"progress","flow_id":"f1"}"#, "progress"), (Rig.form("user"), "too many steps"),
    ])
    func givesUpOnUnknownSteps(answer: String, reason: String) async {
        let rig = Rig(answers: [answer])
        await #expect(throws: PlugSetupError.homeAssistantRefused(reason)) { try await rig.run() }
        #expect(rig.log.all.last == "HA DELETE f1")
    }

    @Test func homeAssistantMayQuoteThePassword() async {
        let transport = MockTransport([
            Rig.flow: [.init(json: Rig.form("credentials"))],
            Rig.flow + "/f1": [.init(status: 400, json: #"{"message":"bad value \#(Rig.password)"}"#)],
        ])
        let pairing = HomeAssistantPairing(client: Fixtures.client(transport), sleep: { _ in })
        await #expect(throws: HomeAssistantError.http(status: 400, message: nil)) {
            try await pairing.add(host: "192.0.2.7", password: Rig.password)
        }
    }

    @Test func waitsUntilThePlugIsAvailable() async throws {
        try await Rig(plugs: ["[]", "[]", Rig.listed(state: "unavailable"), Rig.listed()]).run()

        // The retry only waits: the plug isn't added twice.
        let rig = Rig(plugs: ["[]"] + Array(repeating: "[]", count: 31) + [Rig.listed()])
        await #expect(throws: PlugSetupError.notReadyInHomeAssistant) { try await rig.run() }
        try await rig.run()
        #expect(rig.log.all.filter { $0 == "HA POST flow" }.count == 1)
    }

    @Test func aFailedLastStepIsAllThatRepeats() async throws {
        let rig = Rig(command: .init(status: 500, json: #"{"message":"offline"}"#))
        await #expect(throws: HomeAssistantError.plug("offline")) { try await rig.run() }
        await #expect(throws: HomeAssistantError.plug("offline")) { try await rig.run() }
        #expect(rig.log.all.suffix(2) == ["- setupAccess", "HA POST command"])
        #expect(rig.log.all.filter { $0 == "HA POST flow" }.count == 1)
    }

    @Test(arguments: ["Sys.SetConfig", "Cloud.SetConfig", "Switch.SetConfig", "WiFi.SetConfig", "Shelly.SetAuth"])
    func everyBluetoothCallCanBeRetried(method: String) async throws {
        let rig = Rig(link: [
            method: [.fail(.disconnected), .ok(.null)],
            "Shelly.GetDeviceInfo": method == "Shelly.SetAuth"
                ? [Rig.info(), Rig.info(), Rig.info(), Rig.info(password: true)] : [Rig.info(), Rig.info(), Rig.info(password: true)],
        ])
        await #expect(throws: PlugLinkError.disconnected) { try await rig.run() }
        #expect(try await rig.run().id == "aabbcc001122")
    }

    @Test func cancellingStopsBeforeTheNextStep() async {
        let rig = Rig()
        let task = Task {
            try await rig.setup.run(Rig.plan()) { [log = rig.log] step in
                log.add("- \(step)")
                if step == .password { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!rig.log.all.contains("HA POST flow"))
    }
}
