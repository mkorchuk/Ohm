import Foundation
import Testing
@testable import OhmKit

/// Read-only checks against the real Home Assistant and the real plugs.
/// Never switches a plug and never adds, edits or deletes a schedule: a plug may power the PC.
///
/// Run with:  OHM_LIVE=1 swift test --filter LiveHomeAssistantTests
/// Needs `haURL` and `haToken` in `Secrets.local.json` at the repo root (git-ignored).
@Suite(.enabled(if: LiveSecrets.load() != nil, "Set OHM_LIVE=1 and fill in Secrets.local.json"))
struct LiveHomeAssistantTests {
    let client = HomeAssistantClient(config: LiveSecrets.load()!)

    @Test func readsEveryPlug() async throws {
        let info = try await client.serverInfo()
        let plugs = try await client.plugs()
        print("[live] Home Assistant \(info.version), \(info.timeZone), \(plugs.count) plug(s)")
        #expect(TimeZone(identifier: info.timeZone) != nil)
        #expect(!plugs.isEmpty)

        for found in plugs where found.isAvailable {
            let plug = ShellyPlug(client: client, deviceID: found.homeAssistantID)
            let reading = try await plug.reading()
            let jobs = try await plug.scheduleJobs()
            let timeZone = try await plug.timeZoneID()
            print("[live] \(found.model): on \(reading.isOn.map(String.init) ?? "?"), \(reading.powerWatts ?? -1) W, " +
                  "\(reading.voltageVolts ?? -1) V, \(jobs.count) schedule(s), \(timeZone ?? "no time zone")")
            #expect(reading.isOn != nil)
            #expect(reading.powerWatts != nil)
            #expect(found.powerSensor != nil && found.energySensor != nil)
        }
    }

    @Test func readsStatistics() async throws {
        let plug = try #require(try await client.plugs().first)
        let sensor = try #require(plug.energySensor)
        let rows = try await client.statistics(for: [sensor], period: .fiveMinutes, types: [.change], from: Date().addingTimeInterval(-86_400))
        print("[live] \(rows[sensor]?.count ?? 0) five-minute energy rows in the last day")
        #expect(rows[sensor]?.isEmpty == false)
    }

    @Test func anUnknownPlugIsReportedAsSuch() async {
        await #expect(throws: HomeAssistantError.plugNotFound) {
            try await ShellyPlug(client: client, deviceID: String(repeating: "0", count: 32)).reading()
        }
    }
}

enum LiveSecrets {
    private struct File: Decodable {
        var haURL: String
        var haToken: String
    }

    static func load() -> HomeAssistantConfig? {
        guard ProcessInfo.processInfo.environment["OHM_LIVE"] == "1" else { return nil }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // OhmKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // OhmKit
            .deletingLastPathComponent() // repo root
        guard let data = try? Data(contentsOf: repoRoot.appending(path: "Secrets.local.json")),
              let file = try? JSONDecoder().decode(File.self, from: data)
        else { return nil }
        return HomeAssistantConfig(address: file.haURL, token: file.haToken)
    }
}
