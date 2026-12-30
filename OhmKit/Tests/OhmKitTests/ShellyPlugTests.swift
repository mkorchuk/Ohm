import Foundation
import Testing
@testable import OhmKit

@Suite struct ShellyPlugTests {
    private func transport(_ replies: String...) -> MockTransport { MockTransport(json: [Fixtures.commandPath: replies]) }
    private let ok = Fixtures.answer(#"{"was_on":true}"#)

    /// The plug commands sent, as `(method, params)`.
    private func sent(_ transport: MockTransport) async -> [JSONValue] {
        await transport.requests.compactMap(\.json).map { ["command": $0["command"] ?? nil, "params": $0["params"] ?? nil] }
    }

    @Test func readsThePlugItself() async throws {
        let reading = try await Fixtures.plug(transport(Fixtures.status())).reading()
        #expect(reading == PlugReading(isOn: true, powerWatts: 106.5, voltageVolts: 235.2, currentAmps: 0.524))
    }

    @Test func readsARunningCountdown() async throws {
        let reading = try await Fixtures.plug(transport(Fixtures.status(timer: (1_700_000_000, 600)))).reading()
        #expect(reading.countdownEnds == Date(timeIntervalSince1970: 1_700_000_600))
    }

    /// The one that matters most: a countdown must never switch a running PC off right away.
    @Test(arguments: [true, false])
    func countdownSendsBackTheFreshState(isOn: Bool) async throws {
        let transport = transport(Fixtures.status(on: isOn), ok)
        #expect(try await Fixtures.plug(transport).startCountdown(seconds: 900) == isOn)
        #expect(await sent(transport) == [
            ["command": "Switch.GetStatus", "params": ["id": 0]],
            ["command": "Switch.Set", "params": ["id": 0, "on": .bool(isOn), "toggle_after": 900]],
        ])
    }

    @Test(arguments: [#"{"id":0}"#, #"{"id":0,"output":null}"#])
    func countdownNeedsAKnownState(status: String) async {
        let transport = transport(Fixtures.answer(status), ok)
        await #expect(throws: HomeAssistantError.self) { try await Fixtures.plug(transport).startCountdown(seconds: 900) }
        #expect(await transport.requests.count == 1, "nothing may be sent without a fresh state")
    }

    @Test func countdownStopsWhenTheReadingFails() async {
        let transport = MockTransport([Fixtures.commandPath: [.init(status: 500, json: "{}"), .init(json: ok)]])
        await #expect(throws: HomeAssistantError.self) { try await Fixtures.plug(transport).startCountdown(seconds: 900) }
        await #expect(transport.requests.count == 1)
    }

    /// The user was told "turns on in 15 min", so a plug that's on by now must not get a countdown to off.
    @Test func countdownStopsIfThePlugWasSwitchedMeanwhile() async throws {
        let transport = transport(Fixtures.status(on: true), ok)
        await #expect(throws: HomeAssistantError.self) { try await Fixtures.plug(transport).startCountdown(seconds: 900, from: false) }
        #expect(await transport.requests.count == 1)
        #expect(try await Fixtures.plug(self.transport(Fixtures.status(on: true), ok)).startCountdown(seconds: 900, from: true))
    }

    @Test func cancelKeepsTheStateAndChecksTheTimerIsGone() async throws {
        let running = Fixtures.status(timer: (1_700_000_000, 600))
        let transport = transport(running, ok, Fixtures.status())
        try await Fixtures.plug(transport).cancelCountdown()
        #expect(await sent(transport)[1] == ["command": "Switch.Set", "params": ["id": 0, "on": true]])

        await #expect(throws: HomeAssistantError.self) { try await Fixtures.plug(self.transport(running, ok, running)).cancelCountdown() }
    }

    private func device(powersPC: Bool) -> SmartDevice {
        SmartDevice(id: "aabbcc001122", name: "Desk", model: "Shelly Plug M Gen3", capabilities: [.switchable, .metering],
                    powersPC: powersPC, homeAssistantID: Fixtures.deviceID)
    }

    /// Whatever a screen shows, a PC's plug is read right before it's switched off.
    @Test func neverSwitchesARunningPCOff() async throws {
        let running = transport(Fixtures.status(watts: 106.5), ok)
        #expect(try await Fixtures.plug(running).switchOff(device(powersPC: true))?.powerWatts == 106.5)
        #expect(await running.requests.count == 1)

        for unknown in [#"{"id":0,"output":true}"#, #"{"id":0,"apower":2}"#] {
            let transport = transport(Fixtures.answer(unknown), ok)
            #expect(try await Fixtures.plug(transport).switchOff(device(powersPC: true)) != nil)
            #expect(await transport.requests.count == 1)
        }

        let failing = MockTransport([Fixtures.commandPath: [.init(status: 500, json: "{}"), .init(json: ok)]])
        await #expect(throws: HomeAssistantError.self) { try await Fixtures.plug(failing).switchOff(device(powersPC: true)) }
        #expect(await failing.requests.count == 1)
    }

    @Test func switchesOffAPCInStandbyAndAnythingElse() async throws {
        let off: JSONValue = ["command": "Switch.Set", "params": ["id": 0, "on": false]]
        let standby = transport(Fixtures.status(watts: 3), ok)
        #expect(try await Fixtures.plug(standby).switchOff(device(powersPC: true)) == nil)
        #expect(await sent(standby) == [["command": "Switch.GetStatus", "params": ["id": 0]], off])

        let lamp = transport(ok)
        #expect(try await Fixtures.plug(lamp).switchOff(device(powersPC: false)) == nil)
        #expect(await sent(lamp) == [off])
    }

    @Test func listsAndSendsSchedules() async throws {
        let list = Fixtures.answer(#"{"jobs":[{"id":3,"enable":false,"timespec":"0 30 21 * * *","calls":[{"method":"Switch.Set","params":{"id":0,"on":false}}]}],"rev":2}"#)
        let job = ShellyScheduleJob(id: 3, enable: false, timespec: "0 30 21 * * *",
                                    calls: [.init(method: "Switch.Set", params: ["id": 0, "on": false])])
        let transport = transport(list, Fixtures.answer(#"{"id":4,"rev":3}"#), Fixtures.answer(#"{"rev":4}"#))
        let plug = Fixtures.plug(transport)
        #expect(try await plug.scheduleJobs() == [job])
        #expect(try await plug.createSchedule(job) == 4)
        try await plug.updateSchedule(job)

        let params: JSONValue = ["enable": false, "timespec": "0 30 21 * * *",
                                 "calls": [["method": "Switch.Set", "params": ["id": 0, "on": false]]]]
        let requests = await sent(transport)
        #expect(requests[1] == ["command": "Schedule.Create", "params": params])
        #expect(requests[2]["params"]?["id"] == 3)
    }

    @Test func readsOnlyTheTimeZone() async throws {
        let config = Fixtures.answer(#"{"device":{"name":null},"location":{"tz":"Europe/Warsaw","lat":1.5,"lon":2.5}}"#)
        #expect(try await Fixtures.plug(transport(config)).timeZoneID() == "Europe/Warsaw")
    }
}
