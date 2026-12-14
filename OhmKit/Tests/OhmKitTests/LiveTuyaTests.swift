import Foundation
import Testing
@testable import OhmKit

/// Read-only checks against the real Tuya cloud and the real plug.
/// Never sends commands, because switching the plug would cut power to the PC.
///
/// Run with:  OHM_LIVE=1 swift test --filter LiveTuyaTests
/// Needs `Secrets.local.json` at the repo root (git-ignored).
@Suite(.enabled(if: LiveSecrets.load() != nil, "Set OHM_LIVE=1 and fill in Secrets.local.json"))
struct LiveTuyaTests {
    let secrets = LiveSecrets.load()!

    var client: TuyaClient {
        TuyaClient(credentials: TuyaCredentials(
            accessID: secrets.accessId,
            accessSecret: secrets.accessSecret,
            baseURL: URL(string: secrets.baseURL)!
        ))
    }

    @Test func readsPlugStatusSpecAndInfo() async throws {
        let client = client
        let info = try await client.deviceInfo(secrets.deviceId)
        let spec = try await client.specification(secrets.deviceId)
        let reading = PlugReading(dataPoints: try await client.deviceStatus(secrets.deviceId), specification: spec)
        let device = SmartDevice(info: info, specification: spec)

        print("""
        [live] device: \(info.name) (category \(info.category ?? "?"), online \(info.online.map(String.init) ?? "?"))
        [live] capabilities: \(device.capabilities.map(\.rawValue).sorted())
        [live] spec scales: \(spec.status.compactMap { item in item.integerSpec.map { "\(item.code)=\($0.scale ?? 0)\($0.unit ?? "")" } })
        [live] on: \(reading.isOn.map(String.init) ?? "?"), \(reading.powerWatts ?? -1) W, \(reading.voltageVolts ?? -1) V, \
        \(reading.currentAmps ?? -1) A, \(reading.energyKWh ?? -1) kWh, after outage: \(reading.powerOnBehavior?.rawValue ?? "?")
        [live] PC: \(ComputerPowerState(reading: reading))
        """)

        #expect(reading.isOn != nil)
        #expect(device.capabilities.contains(.switchable))
    }

    /// Read-only: lists the plug's cloud timers. Never adds, edits or deletes one.
    @Test func listsTimers() async throws {
        let timers = try await client.timers(deviceID: secrets.deviceId)
        print("[live] timers: \(timers.count)")
        for timer in timers {
            let schedule = PlugSchedule(timer: timer)
            print("[live]   \(timer.time) loops \(timer.loops ?? "-") date \(timer.date ?? "-") tz \(timer.timezoneId) " +
                  "enable \(timer.enable.map(String.init) ?? "-") \(timer.functions.map { "\($0.code)=\($0.value)" }) " +
                  "→ \(schedule.map { "schedule \($0.turnOn ? "on" : "off") \($0.weekdays.count)d" } ?? "not a plug schedule")")
        }
    }

    /// Read-only: today's power and energy reports.
    @Test func readsUsageHistory() async throws {
        let client = client
        let start = Calendar.current.startOfDay(for: Date())
        let power = try await client.reportLogs(deviceID: secrets.deviceId, code: "cur_power", from: start, to: Date(), maxPages: 3)
        let energy = try await client.reportLogs(deviceID: secrets.deviceId, code: "add_ele", from: start, to: Date(), maxPages: 3)
        let history = UsageHistory(logs: power + energy)
        let stats = history.stats(in: DateInterval(start: start, end: Date()))
        print("[live] today: \(power.count) power reports, \(energy.count) energy reports, " +
              "\(stats.totalKWh) kWh, avg on \(stats.averageWattsWhileOn ?? -1) W, peak \(stats.peakWatts ?? -1) W, " +
              "running \(Int(stats.runningTime / 60)) min")
        #expect(history.power.allSatisfy { $0.watts >= 0 })
    }

    @Test func listsLinkedDevices() async throws {
        let devices = try await client.linkedDevices()
        print("[live] linked devices: \(devices.map { "\($0.name) [\($0.category ?? "?")]" })")
        #expect(devices.contains { $0.id == secrets.deviceId })
    }
}

struct LiveSecrets: Decodable {
    var accessId: String
    var accessSecret: String
    var baseURL: String
    var deviceId: String

    static func load() -> LiveSecrets? {
        guard ProcessInfo.processInfo.environment["OHM_LIVE"] == "1" else { return nil }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // OhmKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // OhmKit
            .deletingLastPathComponent() // repo root
        let file = repoRoot.appending(path: "Secrets.local.json")
        guard let data = try? Data(contentsOf: file),
              let secrets = try? JSONDecoder().decode(LiveSecrets.self, from: data),
              !secrets.accessId.isEmpty, !secrets.accessSecret.isEmpty, !secrets.deviceId.isEmpty
        else { return nil }
        return secrets
    }
}
