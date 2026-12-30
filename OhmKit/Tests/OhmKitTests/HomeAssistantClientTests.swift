import Foundation
import Testing
@testable import OhmKit

@Suite struct HomeAssistantClientTests {
    @Test func sendsTheTokenAndReadsServerInfo() async throws {
        let transport = MockTransport(json: ["/api/config": [#"{"version":"2026.12.4","time_zone":"Europe/Warsaw","latitude":1.5}"#]])
        let info = try await Fixtures.client(transport).serverInfo()
        #expect(info == HomeAssistantInfo(version: "2026.12.4", timeZone: "Europe/Warsaw"))
        let request = await transport.requests[0]
        #expect(request.url?.absoluteString == "https://ha.example.ts.net/api/config")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer testToken")
    }

    @Test func plugCommandAsksForTheAnswer() async throws {
        let transport = MockTransport(json: [Fixtures.commandPath: [Fixtures.answer(#"{"was_on":true}"#)]])
        let result: JSONValue = try await Fixtures.client(transport).command("Switch.Set", params: ["id": 0, "on": true], deviceID: "dev")
        #expect(result == ["was_on": true])
        let request = await transport.requests[0]
        #expect(request.httpMethod == "POST")
        #expect(request.url?.query() == "return_response")
        #expect(request.json == ["device_id": "dev", "command": "Switch.Set", "params": ["id": 0, "on": true]])
    }

    @Test(arguments: [
        (401, "{}", HomeAssistantError.unauthorized),
        (403, "{}", .unauthorized),
        (502, "", .unreachable(.cannotConnectToHost)),
        (400, #"{"message":"Device with ID dev was not found"}"#, .plugNotFound),
        (400, #"{"message":"Command not allowed"}"#, .plug("Command not allowed")),
        (500, #"{"message":"Command failed"}"#, .plug("Command failed")),
        (500, "oops", .plug("HTTP 500")),
        (200, "not json", .badResponse),
    ])
    func commandErrors(status: Int, body: String, expected: HomeAssistantError) async {
        let transport = MockTransport([Fixtures.commandPath: [.init(status: status, json: body)]])
        await #expect(throws: expected) {
            let _: JSONValue = try await Fixtures.client(transport).command("Switch.GetStatus", deviceID: "dev")
        }
    }

    @Test func otherServerErrorsArentAboutThePlug() async {
        let transport = MockTransport(["/api/config": [.init(status: 500, json: #"{"message":"boom"}"#)]])
        await #expect(throws: HomeAssistantError.http(status: 500, message: "boom")) {
            try await Fixtures.client(transport).serverInfo()
        }
        #expect(!HomeAssistantError.http(status: 500, message: nil).isAboutThePlug)
        #expect(HomeAssistantError.plugNotFound.isAboutThePlug)
    }

    @Test func networkFailureIsUnreachable() async {
        await #expect(throws: HomeAssistantError.unreachable(.unsupportedURL)) {
            try await Fixtures.client(MockTransport(json: [:])).serverInfo()
        }
    }

    @Test func findsOnlyPlugsThatUnderstandTheCommands() async throws {
        func entity(_ id: String, state: String = "1", dc: String = "null", dev: String, model: String, modelID: String, mac: String) -> String {
            #"{"entity":"\#(id)","state":"\#(state)","deviceClass":\#(dc),"device":"\#(dev)","name":"\#(dev) name","model":"\#(model)","modelID":"\#(modelID)","identifiers":[["shelly","\#(mac)"]]}"#
        }
        let plugM = { (id: String, dc: String) in entity(id, dc: dc, dev: "d1", model: "Shelly Plug M Gen3", modelID: "S3PL-30110EU", mac: Fixtures.mac) }
        let list = [
            plugM("sensor.a_energy_returned", #""energy""#), plugM("sensor.a_energy", #""energy""#),
            plugM("sensor.a_power", #""power""#), plugM("switch.a", "null"),
            entity("switch.old", dev: "d2", model: "Shelly Plug S", modelID: "SHPLG-S", mac: "AABBCC001133"),
            entity("switch.relay", dev: "d3", model: "Shelly 1 Mini Gen3", modelID: "S3SW-001X8EU", mac: "AABBCC001144"),
            entity("switch.gone", state: "unavailable", dev: "d4", model: "Shelly Plug S Gen3", modelID: "S3PL-00112EU", mac: "AABBCC001155"),
        ].joined(separator: ",")
        let transport = MockTransport(json: ["/api/template": ["[\(list)]"]])
        let plugs = try await Fixtures.client(transport).plugs()
        #expect(plugs == [
            DiscoveredPlug(id: "aabbcc001122", homeAssistantID: "d1", name: "d1 name", model: "Shelly Plug M Gen3",
                           powerSensor: "sensor.a_power", energySensor: "sensor.a_energy", isAvailable: true),
            DiscoveredPlug(id: "aabbcc001155", homeAssistantID: "d4", name: "d4 name", model: "Shelly Plug S Gen3",
                           powerSensor: nil, energySensor: nil, isAvailable: false),
        ])
    }

    @Test func readsStatistics() async throws {
        let transport = MockTransport(json: [Fixtures.statisticsPath: [Fixtures.answer("""
        {"statistics":{"sensor.e":[{"start":"2026-12-30T16:00:00+00:00","end":"2026-12-30T17:00:00+00:00","change":0.25}]}}
        """)]])
        let start = Date(timeIntervalSince1970: 1_798_646_400)
        let rows = try await Fixtures.client(transport).statistics(for: ["sensor.e", "sensor.none"], period: .hour, types: [.mean, .change], from: start)
        #expect(rows == ["sensor.e": [StatisticRow(start: start, end: start.addingTimeInterval(3600), change: 0.25)]])
        #expect(await transport.requests[0].json == [
            "statistic_ids": ["sensor.e", "sensor.none"], "period": "hour", "types": ["change", "mean"],
            "start_time": "2026-12-30T16:00:00Z", "units": ["energy": "kWh", "power": "W"],
        ])
    }

    @Test func setupStepsDecode() async throws {
        let flow = "/api/config/config_entries/flow"
        let transport = MockTransport(json: [
            flow: [#"{"type":"form","flow_id":"f1","handler":"shelly","step_id":"user","data_schema":[],"errors":null}"#],
            flow + "/f1": [
                #"{"type":"form","flow_id":"f1","step_id":"credentials","errors":{"base":"invalid_auth"}}"#,
                #"{"type":"abort","flow_id":"f1","reason":"already_configured"}"#,
                #"{"type":"create_entry","flow_id":"f1","title":"x","result":{}}"#,
            ],
        ])
        let client = Fixtures.client(transport)
        #expect(try await client.startSetup(of: "shelly") == SetupStep(flowID: "f1", kind: .form(step: "user", errors: [:])))
        #expect(try await client.continueSetup("f1", with: ["host": "h"]).kind == .form(step: "credentials", errors: ["base": "invalid_auth"]))
        #expect(try await client.continueSetup("f1", with: [:]).kind == .aborted(reason: "already_configured"))
        #expect(try await client.continueSetup("f1", with: [:]).kind == .done)
        #expect(await transport.requests[0].json == ["handler": "shelly"])
    }

    @Test(arguments: ["http://ha.example.ts.net", "https://ha.example.ts.net/lovelace", "https://u@ha.example.ts.net", ""])
    func configRejects(address: String) {
        #expect(HomeAssistantConfig(address: address, token: "t") == nil)
    }

    @Test func configTidiesInput() {
        #expect(HomeAssistantConfig(address: " ha.example.ts.net/ ", token: " t\n")?.url.absoluteString == "https://ha.example.ts.net")
        #expect(HomeAssistantConfig(address: "ha.example.ts.net", token: "a b") == nil)
    }
}
