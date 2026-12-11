import Foundation
import Testing
@testable import OhmKit

@Suite struct TimerClientTests {
    let timerPath = "/v2.0/cloud/timer/device/\(Fixtures.deviceID)"

    /// Shape from Tuya's "Query timers" documentation example.
    let listJSON = """
    {"success":true,"t":1,"result":[{"date":"00000000","functions":[{"code":"switch_1","value":true}],
    "loops":"1111111","alias_name":"Test 1-3","timer_id":"1001","timezone_id":"Europe/Kyiv","time":"14:52"},
    {"date":"20261212","functions":[{"code":"switch_1","value":false}],"loops":"0000000",
    "alias_name":"x","timer_id":2002,"timezone_id":"Europe/Kyiv","time":"07:05","enable":false}]}
    """

    func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func listsTimers() async throws {
        let transport = MockTransport(json: ["/v1.0/token": [Fixtures.token()], timerPath: [listJSON]])
        let timers = try await Fixtures.makeClient(transport).timers(deviceID: Fixtures.deviceID)

        #expect(timers.count == 2)
        #expect(timers[0].timerId == "1001")
        #expect(timers[0].aliasName == "Test 1-3")
        #expect(timers[0].timezoneId == "Europe/Kyiv")
        #expect(timers[0].functions == [TuyaCommand(code: "switch_1", value: .bool(true))])
        #expect(timers[0].enable == nil)
        #expect(timers[1].timerId == "2002") // numeric ID accepted
        #expect(timers[1].enable == false)
        #expect(await transport.requests.last?.httpMethod == "GET")
    }

    @Test func addsTimerWithSnakeCaseBody() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            timerPath: [#"{"success":true,"t":1,"result":{"timer_id":"3003"}}"#],
        ])
        let timer = TuyaTimer(
            timerId: "ignored", aliasName: "Ohm: on", time: "08:30", timezoneId: "Europe/Kyiv",
            loops: "0111110", functions: [TuyaCommand(code: "switch_1", value: .bool(true))], enable: true
        )
        let id = try await Fixtures.makeClient(transport).addTimer(timer, deviceID: Fixtures.deviceID)
        #expect(id == "3003")

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "POST")
        let json = try body(request)
        #expect(json["alias_name"] as? String == "Ohm: on")
        #expect(json["timezone_id"] as? String == "Europe/Kyiv")
        #expect(json["time"] as? String == "08:30")
        #expect(json["loops"] as? String == "0111110")
        #expect(json["timer_id"] == nil)
        #expect(json["enable"] == nil)
        let functions = try #require(json["functions"] as? [[String: Any]])
        #expect(functions.first?["code"] as? String == "switch_1")
        #expect(functions.first?["value"] as? Bool == true)
    }

    @Test func addAcceptsDocumentedTimeIdSpelling() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            timerPath: [#"{"success":true,"t":1,"result":{"time_id":42}}"#],
        ])
        let timer = TuyaTimer(aliasName: "a", time: "08:30", timezoneId: "UTC", functions: [])
        #expect(try await Fixtures.makeClient(transport).addTimer(timer, deviceID: Fixtures.deviceID) == "42")
    }

    @Test func updatesTimerAndToleratesMissingResult() async throws {
        let transport = MockTransport(json: ["/v1.0/token": [Fixtures.token()], timerPath: [#"{"success":true,"t":1}"#]])
        let timer = TuyaTimer(timerId: "1001", aliasName: "a", time: "09:00", timezoneId: "UTC", functions: [])
        try await Fixtures.makeClient(transport).updateTimer(timer, deviceID: Fixtures.deviceID)

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "PUT")
        #expect(try body(request)["timer_id"] as? String == "1001")
    }

    @Test func togglesTimerState() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            timerPath + "/state": [#"{"success":true,"t":1,"result":true}"#],
        ])
        try await Fixtures.makeClient(transport).setTimerEnabled(false, timerID: "1001", deviceID: Fixtures.deviceID)

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "PUT")
        let json = try body(request)
        #expect(json["timer_id"] as? String == "1001")
        #expect(json["enable"] as? Bool == false)
    }

    @Test func deletesTimersWithIDsInQueryAndBody() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            timerPath + "/batch": [#"{"success":true,"t":1,"result":true}"#],
        ])
        try await Fixtures.makeClient(transport).deleteTimers(["1001", "2002"], deviceID: Fixtures.deviceID)

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.query == "timer_ids=1001,2002")
        #expect(try body(request)["timer_ids"] as? String == "1001,2002")
    }

    @Test func falseResultIsRejected() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            timerPath + "/state": [#"{"success":true,"t":1,"result":false}"#],
        ])
        await #expect(throws: TuyaError.commandRejected) {
            try await Fixtures.makeClient(transport).setTimerEnabled(true, timerID: "1", deviceID: Fixtures.deviceID)
        }
    }

    @Test func countdownIsAnIntegerCommand() async throws {
        let commands = "/v1.0/devices/\(Fixtures.deviceID)/commands"
        let transport = MockTransport(json: ["/v1.0/token": [Fixtures.token()], commands: [#"{"success":true,"t":1,"result":true}"#]])
        try await Fixtures.makeClient(transport).setCountdown(3600, deviceID: Fixtures.deviceID)

        let request = try #require(await transport.requests.last)
        let data = try #require(request.httpBody)
        #expect(String(data: data, encoding: .utf8) == #"{"commands":[{"code":"countdown_1","value":3600}]}"#)
    }
}

@Suite struct PlugScheduleTests {
    func timer(_ time: String, loops: String?, date: String? = nil, value: TuyaValue = .bool(true),
               code: String = "switch_1", enable: Bool? = nil) -> TuyaTimer {
        TuyaTimer(timerId: "7", aliasName: "", time: time, timezoneId: "Europe/Kyiv", date: date, loops: loops,
                  functions: [TuyaCommand(code: code, value: value)], enable: enable)
    }

    @Test func readsRepeatingScheduleSundayFirst() throws {
        let schedule = try #require(PlugSchedule(timer: timer("08:30", loops: "0111110", date: "00000000")))
        #expect(schedule.hour == 8 && schedule.minute == 30)
        #expect(schedule.weekdays == Weekday.workdays)
        #expect(schedule.turnOn)
        #expect(schedule.isEnabled)
        #expect(schedule.oneOffDate == nil)
        #expect(schedule.timerID == "7")
    }

    @Test func readsOneOffSchedule() throws {
        let schedule = try #require(PlugSchedule(timer: timer("23:05", loops: "0000000", date: "20261212",
                                                              value: .bool(false), enable: false)))
        #expect(schedule.weekdays.isEmpty)
        #expect(!schedule.turnOn)
        #expect(!schedule.isEnabled)
        #expect(schedule.oneOffDate == "20261212")
    }

    @Test func ignoresTimersThatAreNotPlainSwitchSchedules() {
        #expect(PlugSchedule(timer: timer("08:30", loops: "1111111", code: "countdown_1")) == nil)
        #expect(PlugSchedule(timer: timer("08:30", loops: "1111111", value: .int(1))) == nil)
        #expect(PlugSchedule(timer: timer("8.30", loops: "1111111")) == nil)
    }

    @Test func roundTripsToTuyaTimer() {
        let schedule = PlugSchedule(timerID: "7", hour: 7, minute: 5, weekdays: Weekday.weekend,
                                    turnOn: false, timeZoneID: "Europe/Kyiv")
        let timer = schedule.tuyaTimer()
        #expect(timer.time == "07:05")
        #expect(timer.loops == "1000001")
        #expect(timer.date == nil)
        #expect(timer.timerId == "7")
        #expect(timer.functions == [TuyaCommand(code: "switch_1", value: .bool(false))])
        #expect(PlugSchedule(timer: timer) == schedule)
    }

    @Test func oneOffGetsNextOccurrenceInItsTimeZone() {
        // 2026-12-11 20:00 in Kyiv (UTC+2) = 18:00 UTC
        let now = Date(timeIntervalSince1970: 1_797_012_000)
        let later = PlugSchedule(hour: 21, minute: 0, weekdays: [], turnOn: true, timeZoneID: "Europe/Kyiv")
        let earlier = PlugSchedule(hour: 6, minute: 0, weekdays: [], turnOn: true, timeZoneID: "Europe/Kyiv")
        #expect(later.tuyaTimer(now: now).date == "20261211")
        #expect(earlier.tuyaTimer(now: now).date == "20261212")
        #expect(later.tuyaTimer(now: now).loops == "0000000")
    }
}
