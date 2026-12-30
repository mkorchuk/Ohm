import Foundation
import Testing
@testable import OhmKit

private let warsaw = TimeZone(identifier: "Europe/Warsaw")!
private let newYork = TimeZone(identifier: "America/New_York")!

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func job(_ timespec: String, id: Int = 7, on: Bool = true, enable: Bool = true) -> ShellyScheduleJob {
    ShellyScheduleJob(id: id, enable: enable, timespec: timespec,
                      calls: [.init(method: "Switch.Set", params: ["id": 0, "on": .bool(on)])])
}

@Suite struct PlugScheduleFormatTests {
    @Test(arguments: [
        ("0 30 8 * * MON,TUE,WED,THU,FRI", Weekday.workdays),
        ("0 30 8 * * 1-5", Weekday.workdays),
        ("30 8 * * mon-fri", Weekday.workdays),
        ("00 30 08 ? * 1,2,3,4,5 *", Weekday.workdays),
        ("0 30 8 * * SAT,SUN", Weekday.weekend),
        ("0 30 8 * * 6-7", Weekday.weekend),
        ("0 30 8 * * 0,6", Weekday.weekend),
        ("0 30 8 * * sat-sun", Weekday.weekend),
        ("0 30 8 * * 7", [.sunday]),
        ("0 30 8 * * FRI-MON", [.friday, .saturday, .sunday, .monday]),
        ("0 30 8 * * 5-1", [.friday, .saturday, .sunday, .monday]),
        ("0 30 8 * * 7-2", [.sunday, .monday, .tuesday]),
        ("0 30 8 * * MON-WED,6", [.monday, .tuesday, .wednesday, .saturday]),
        ("0 30 8 * * */2", [.sunday, .tuesday, .thursday, .saturday]),
        ("0 30 8 * * 1-5/2", [.monday, .wednesday, .friday]),
        ("0 30 8 * * *", Set(Weekday.allCases)),
        ("0 30 8 * * ?", Set(Weekday.allCases)),
        ("0 30 8 * * 0-7", Set(Weekday.allCases)),
        (" 0  30 8 * *\tMON-SUN ", Set(Weekday.allCases)),
    ] as [(String, Set<Weekday>)])
    func readsWeeklySchedules(timespec: String, weekdays: Set<Weekday>) {
        #expect(PlugSchedule(job: job(timespec))
            == PlugSchedule(jobID: 7, hour: 8, minute: 30, weekdays: weekdays, turnOn: true))
    }

    @Test(arguments: ["0 30 21 31 12 * 2026", "0 30 21 31 DEC ? 2026", "0 30 21 31 dec * 2026"])
    func readsOneOffs(timespec: String) {
        #expect(PlugSchedule(job: job(timespec, on: false, enable: false)) == PlugSchedule(
            jobID: 7, hour: 21, minute: 30, weekdays: [], turnOn: false, isEnabled: false,
            oneOffDay: .init(year: 2026, month: 12, day: 31)
        ))
    }

    @Test(arguments: [
        "@sunrise", "@sunset-0h30m * * MON", "@daily", "",
        "15 30 8 * * *", "* 30 8 * * *", // seconds
        "0 */5 8 * * *", "0 0,30 8 * * *", "0 30 8-10 * * *", "0 30 * * * *", // several times a day
        "0 60 8 * * *", "0 30 24 * * *", "0 +5 8 * * *", "0 -0 8 * * *",
        "0 30 21 31 12 *", "0 30 21 31 12 * *", "0 30 21 1 * *", "0 30 21 * 12 *", // repeats monthly or yearly
        "0 30 21 * * * 2026", "0 30 21 * * MON 2026", "0 30 21 31 12 THU 2026", "0 30 21 1,2 12 * 2026",
        "0 30 21 31 2 * 2026", "0 30 21 29 2 * 2027", "0 30 21 1 13 * 2026", // never happens
        "0 30 8 * * 8", "0 30 8 * * MON-", "0 30 8 * * MON,", "0 30 8 * * 1-3-5", "0 30 8 * * FUN",
        "0 30 8 * * */0", "0 30 8 * * 1/2", "0 30 8 * * 5-1/2", "0 30 8 * * 1-5/2/2",
        "30 8 * *", "0 30 8 * * * * *",
    ])
    func leavesOtherTimingsAlone(timespec: String) {
        #expect(PlugSchedule(job: job(timespec)) == nil)
    }

    @Test func leavesOtherActionsAlone() {
        func reads(_ calls: ShellyScheduleJob.Call...) -> Bool {
            PlugSchedule(job: ShellyScheduleJob(id: 1, timespec: "0 30 8 * * *", calls: calls)) != nil
        }
        #expect(reads(.init(method: "switch.set", params: ["id": 0, "on": true])))

        #expect(!reads())
        #expect(!reads(.init(method: "Switch.Set", params: ["id": 0, "on": true]),
                       .init(method: "Switch.Set", params: ["id": 0, "on": false])))
        #expect(!reads(.init(method: "Switch.Toggle", params: ["id": 0])))
        #expect(!reads(.init(method: "Switch.Set")))
        #expect(!reads(.init(method: "Switch.Set", params: ["id": 1, "on": true])))
        #expect(!reads(.init(method: "Switch.Set", params: ["on": true])))
        #expect(!reads(.init(method: "Switch.Set", params: ["id": 0, "on": 1])))
        #expect(!reads(.init(method: "Switch.Set", params: ["id": 0, "on": "true"])))
        #expect(!reads(.init(method: "Switch.Set", params: ["id": 0, "on": true, "toggle_after": 60])))
    }

    @Test(arguments: [
        (Set(Weekday.allCases), nil, "0 5 7 * * *"),
        (Weekday.workdays, nil, "0 5 7 * * MON,TUE,WED,THU,FRI"),
        (Weekday.weekend, nil, "0 5 7 * * SUN,SAT"),
        ([], PlugSchedule.Day(year: 2027, month: 1, day: 5), "0 5 7 5 1 * 2027"),
    ] as [(Set<Weekday>, PlugSchedule.Day?, String)])
    func writesAndReadsBack(weekdays: Set<Weekday>, day: PlugSchedule.Day?, timespec: String) throws {
        let schedule = PlugSchedule(jobID: 7, hour: 7, minute: 5, weekdays: weekdays, turnOn: false,
                                    isEnabled: false, oneOffDay: day)
        let written = try #require(schedule.job)
        #expect(written == job(timespec, on: false, enable: false))
        #expect(PlugSchedule(job: written) == schedule)
    }

    @Test func oneOffWithoutADateCannotBeWritten() {
        #expect(PlugSchedule(hour: 7, minute: 5, weekdays: [], turnOn: true).job == nil)
    }
}

@Suite struct PlugScheduleTimeTests {
    private func once(_ hour: Int, _ minute: Int = 0, on day: PlugSchedule.Day? = nil) -> PlugSchedule {
        PlugSchedule(hour: hour, minute: minute, weekdays: [], turnOn: true, oneOffDay: day)
    }

    @Test func picksTheNextOccurrenceInThePlugsTimeZone() {
        let now = date("2026-12-31T19:00:00Z") // 20:00 in Warsaw, 14:00 in New York
        #expect(once(21).upcomingDay(in: warsaw, now: now) == .init(year: 2026, month: 12, day: 31))
        #expect(once(20).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 1, day: 1))
        #expect(once(6).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 1, day: 1))
        #expect(once(20).upcomingDay(in: newYork, now: now) == .init(year: 2026, month: 12, day: 31))
    }

    @Test func thePlugsDateCanDifferFromUTC() {
        let now = date("2026-12-31T23:30:00Z") // Already 2027 in Warsaw
        #expect(once(1).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 1, day: 1))
    }

    @Test func keepsAComingDateAndReplacesAPastOne() {
        let now = date("2026-12-31T19:00:00Z")
        let coming = PlugSchedule.Day(year: 2027, month: 3, day: 1)
        #expect(once(6, on: coming).upcomingDay(in: warsaw, now: now) == coming)
        let past = PlugSchedule.Day(year: 2026, month: 12, day: 30)
        #expect(once(6, on: past).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 1, day: 1))
    }

    @Test func skipsATimeTheClockJumpsOver() {
        // Warsaw goes from 02:00 to 03:00 on 28 March 2027.
        let now = date("2027-03-27T20:00:00Z")
        #expect(once(2, 30).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 3, day: 29))
        #expect(once(3, 30).upcomingDay(in: warsaw, now: now) == .init(year: 2027, month: 3, day: 28))
    }

    @Test func daylightSavingMovesTheMomentAOneOffIsPast() {
        // 08:00 is 07:00 UTC in winter and 06:00 UTC in summer.
        let summer = once(8, on: .init(year: 2027, month: 3, day: 28))
        #expect(!summer.isPast(in: warsaw, now: date("2027-03-28T05:59:59Z")))
        #expect(summer.isPast(in: warsaw, now: date("2027-03-28T06:00:00Z")))
        let winter = once(8, on: .init(year: 2027, month: 3, day: 27))
        #expect(!winter.isPast(in: warsaw, now: date("2027-03-27T06:59:59Z")))
        #expect(winter.isPast(in: warsaw, now: date("2027-03-27T07:00:00Z")))
    }

    @Test func aTimeThatComesTwiceCountsAsPastAfterTheFirst() {
        // Warsaw goes from 03:00 back to 02:00 on 25 October 2026, so 02:30 is 00:30 and 01:30 UTC.
        let schedule = once(2, 30, on: .init(year: 2026, month: 10, day: 25))
        #expect(!schedule.isPast(in: warsaw, now: date("2026-10-25T00:29:00Z")))
        #expect(schedule.isPast(in: warsaw, now: date("2026-10-25T00:31:00Z")))
        #expect(schedule.upcomingDay(in: warsaw, now: date("2026-10-25T00:31:00Z")) == .init(year: 2026, month: 10, day: 26))
    }

    @Test func pastOneOffsAreNotActive() {
        let now = date("2026-12-31T19:00:00Z")
        var past = once(6, on: .init(year: 2026, month: 12, day: 31))
        #expect(past.isPast(in: warsaw, now: now) && !past.isActive(in: warsaw, now: now))
        past.weekdays = [.monday] // A repeating schedule is never past.
        #expect(past.isActive(in: warsaw, now: now))
        past.isEnabled = false
        #expect(!past.isActive(in: warsaw, now: now))
    }

    @Test func comparesTimeZonesByTheirClocks() {
        let now = date("2026-12-31T19:00:00Z")
        #expect(warsaw.matches(TimeZone(identifier: "Europe/Berlin")!, from: now))
        #expect(!warsaw.matches(newYork, from: now))
        // The same in winter, but Lagos has no summer time.
        #expect(!warsaw.matches(TimeZone(identifier: "Africa/Lagos")!, from: now))
    }
}

/// A plug behind a fake Home Assistant that really keeps schedules.
private actor FakePlug: HTTPTransport {
    private(set) var jobs: [ShellyScheduleJob]
    private(set) var changes: [String] = []
    private(set) var timeZoneReads = 0
    private var timeZone: String?
    private var failing: Set<String>

    init(jobs: [ShellyScheduleJob] = [], timeZone: String? = "Europe/Warsaw", failing: Set<String> = []) {
        self.jobs = jobs
        self.timeZone = timeZone
        self.failing = failing
    }

    func replaceJobs(_ jobs: [ShellyScheduleJob]) { self.jobs = jobs }
    func setTimeZone(_ id: String?) { timeZone = id }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard case .string(let command)? = request.json?["command"] else { throw URLError(.badURL) }
        let params = request.json?["params"]
        if failing.contains(command) { throw URLError(.timedOut) }
        var answer: JSONValue = [:]
        switch command {
        case "Schedule.List":
            answer = ["jobs": .array(jobs.map { .object($0.params(withID: true)) })]
        case "Sys.GetConfig":
            timeZoneReads += 1
            answer = ["location": ["tz": timeZone.map(JSONValue.string) ?? .null]]
        case "Schedule.Create":
            changes.append(command)
            let id = (jobs.map(\.id).max() ?? 0) + 1
            jobs.append(try job(params, id: id))
            answer = ["id": .int(id)]
        case "Schedule.Update":
            changes.append(command)
            let index = try index(params)
            if params?["timespec"] == nil {
                jobs[index].enable = params?["enable"]?.boolValue ?? jobs[index].enable
            } else {
                jobs[index] = try job(params, id: jobs[index].id)
            }
        case "Schedule.Delete":
            changes.append(command)
            jobs.remove(at: try index(params))
        default: throw URLError(.unsupportedURL)
        }
        let body = try JSONEncoder().encode(["service_response": answer])
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private func index(_ params: JSONValue?) throws -> Int {
        guard let index = jobs.firstIndex(where: { $0.id == params?["id"]?.intValue }) else { throw URLError(.badURL) }
        return index
    }

    private func job(_ params: JSONValue?, id: Int) throws -> ShellyScheduleJob {
        guard case .object(var object)? = params else { throw URLError(.badURL) }
        object["id"] = .int(id)
        return try JSONDecoder().decode(ShellyScheduleJob.self, from: JSONEncoder().encode(object))
    }
}

@Suite struct PlugScheduleStoreTests {
    /// 20:00 on Thursday 31 December 2026 in Warsaw.
    private let now = date("2026-12-31T19:00:00Z")
    private let foreign = ShellyScheduleJob(id: 1, timespec: "@sunset", calls: [.init(method: "Switch.Toggle", params: ["id": 0])])
    /// Ran this morning. The plug still has it enabled.
    private let done = job("0 0 6 31 12 * 2026", id: 2)

    private func store(_ plug: FakePlug) -> PlugScheduleStore {
        let client = HomeAssistantClient(config: Fixtures.config, transport: plug)
        return PlugScheduleStore(plug: ShellyPlug(client: client, deviceID: Fixtures.deviceID), now: { [now] in now })
    }

    @Test func loadsSortedAndCountsTheRest() async throws {
        let plug = FakePlug(jobs: [job("0 0 22 * * *", id: 3), foreign, job("0 30 7 * * 1-5", id: 4), done])
        let store = store(plug)
        let contents = try await store.load()
        #expect(contents.schedules.map(\.time) == ["06:00", "07:30", "22:00"])
        #expect(contents.otherCount == 1)
        #expect(contents.timeZone == warsaw)

        _ = try await store.load()
        #expect(await plug.timeZoneReads == 1)
    }

    @Test func loadsWithoutATimeZone() async throws {
        for plug in [FakePlug(jobs: [done], timeZone: nil), FakePlug(jobs: [done], timeZone: "Not/AZone"),
                     FakePlug(jobs: [done], failing: ["Sys.GetConfig"])] {
            let contents = try await store(plug).load()
            #expect(contents.schedules.count == 1)
            #expect(contents.timeZone == nil)
        }
    }

    @Test func addsWeeklySchedulesWithoutNeedingATimeZone() async throws {
        let plug = FakePlug(jobs: [foreign], timeZone: nil)
        let saved = try await store(plug).save(PlugSchedule(hour: 8, minute: 0, weekdays: [.monday], turnOn: true))
        #expect(saved.jobID == 2)
        #expect(await plug.jobs == [foreign, job("0 0 8 * * MON", id: 2)])
    }

    @Test func addsAOneOffAtItsNextOccurrence() async throws {
        let plug = FakePlug()
        let store = store(plug)
        _ = try await store.save(PlugSchedule(hour: 21, minute: 30, weekdays: [], turnOn: false))
        _ = try await store.save(PlugSchedule(hour: 6, minute: 0, weekdays: [], turnOn: true))
        #expect(await plug.jobs == [job("0 30 21 31 12 * 2026", id: 1, on: false), job("0 0 6 1 1 * 2027", id: 2)])
    }

    @Test func neverGuessesTheDateOfAOneOff() async throws {
        let once = PlugSchedule(hour: 6, minute: 0, weekdays: [], turnOn: true)
        let plug = FakePlug(timeZone: nil)
        let store = store(plug)
        await #expect(throws: PlugScheduleError.noTimeZone) { try await store.save(once) }
        let unreadable = FakePlug(failing: ["Sys.GetConfig"])
        await #expect(throws: HomeAssistantError.unreachable(.timedOut)) { try await self.store(unreadable).save(once) }
        #expect(await plug.changes.isEmpty)
        #expect(await unreadable.changes.isEmpty)

        // Works once the plug has a time zone, without making a new store.
        await plug.setTimeZone("Europe/Warsaw")
        _ = try await store.save(once)
        #expect(await plug.jobs.count == 1)
    }

    @Test func theLimitCountsEveryJob() async throws {
        let new = PlugSchedule(hour: 8, minute: 0, turnOn: true)
        let almostFull = [foreign, done] + (3...19).map { job("0 0 9 * * *", id: $0) }
        let plug = FakePlug(jobs: almostFull)
        let store = store(plug)
        _ = try await store.save(new)
        #expect(await plug.jobs.count == 20)
        await #expect(throws: PlugScheduleError.full) { try await store.save(new) }
        #expect(await plug.jobs.count == 20)

        // Changing one still works on a full plug.
        let shown = try #require(PlugSchedule(job: almostFull[2]))
        var edited = shown
        edited.minute = 15
        _ = try await store.save(edited, replacing: shown)
        #expect(await plug.jobs[2] == job("0 15 9 * * *", id: 3))
    }

    @Test func editingAPastOneOffRunsItAgain() async throws {
        for enable in [true, false] {
            var stored = done
            stored.enable = enable
            let plug = FakePlug(jobs: [foreign, stored])
            let shown = try #require(PlugSchedule(job: stored))
            var edited = shown
            edited.turnOn = false
            let saved = try await store(plug).save(edited, replacing: shown)
            #expect(saved.isActive(in: warsaw, now: now))
            #expect(await plug.jobs == [foreign, job("0 0 6 1 1 * 2027", id: 2, on: false)])
        }
    }

    @Test func editingKeepsAComingDateAndADisabledState() async throws {
        let stored = job("0 0 6 5 1 * 2027", id: 2, enable: false)
        let plug = FakePlug(jobs: [stored])
        let shown = try #require(PlugSchedule(job: stored))
        var edited = shown
        edited.turnOn = false
        _ = try await store(plug).save(edited, replacing: shown)
        #expect(await plug.jobs == [job("0 0 6 5 1 * 2027", id: 2, on: false, enable: false)])
    }

    @Test func aOneOffCanBecomeWeekly() async throws {
        let plug = FakePlug(jobs: [done])
        let shown = try #require(PlugSchedule(job: done))
        var edited = shown
        edited.weekdays = [.sunday]
        let saved = try await store(plug).save(edited, replacing: shown)
        #expect(saved.oneOffDay == nil)
        #expect(await plug.jobs == [job("0 0 6 * * SUN", id: 2)])
    }

    @Test func turnsSchedulesOnAndOffWithoutRewritingThem() async throws {
        let stored = job("0 30 7 * * 1-5", id: 4)
        let plug = FakePlug(jobs: [stored])
        let store = store(plug)
        let off = try await store.setEnabled(false, for: #require(PlugSchedule(job: stored)))
        #expect(!off.isEnabled)
        #expect(await plug.jobs == [job("0 30 7 * * 1-5", id: 4, enable: false)])
        #expect(try await store.setEnabled(true, for: off).isEnabled)
        #expect(await plug.jobs == [stored])
    }

    @Test func turningAPastOneOffOnGivesItANewDate() async throws {
        let plug = FakePlug(jobs: [done])
        let shown = try #require(PlugSchedule(job: done))
        let saved = try await store(plug).setEnabled(true, for: shown)
        #expect(saved.oneOffDay == .init(year: 2027, month: 1, day: 1))
        #expect(await plug.jobs == [job("0 0 6 1 1 * 2027", id: 2)])

        let noZone = FakePlug(jobs: [done], timeZone: nil)
        await #expect(throws: PlugScheduleError.noTimeZone) { try await self.store(noZone).setEnabled(true, for: shown) }
        #expect(await noZone.jobs == [done])
    }

    /// The plug can give a deleted schedule's ID to a new job.
    @Test func neverChangesAJobThatIsNoLongerTheOneShown() async throws {
        let shown = try #require(PlugSchedule(job: done))
        var foreignNow = foreign
        foreignNow.id = 2
        for now in [foreignNow, job("0 0 22 * * *", id: 2, on: false)] {
            let plug = FakePlug(jobs: [now])
            let store = store(plug)
            await #expect(throws: PlugScheduleError.changedElsewhere) { try await store.save(shown, replacing: shown) }
            await #expect(throws: PlugScheduleError.changedElsewhere) { try await store.setEnabled(false, for: shown) }
            await #expect(throws: PlugScheduleError.changedElsewhere) { try await store.delete(shown) }
            #expect(await plug.jobs == [now])
            #expect(await plug.changes.isEmpty)
        }
    }

    @Test func deletesOnlyTheOneShown() async throws {
        let plug = FakePlug(jobs: [foreign, done])
        let store = store(plug)
        let shown = try #require(PlugSchedule(job: done))
        try await store.delete(shown)
        #expect(await plug.jobs == [foreign])
        try await store.delete(shown) // Already gone, which is what was asked for.
        #expect(await plug.changes == ["Schedule.Delete"])
    }
}
