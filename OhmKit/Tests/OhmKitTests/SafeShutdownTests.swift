import Foundation
import Testing
@testable import OhmKit

/// Scripted plug, helper and clock for `SafeShutdown`. Records every cut.
private actor Scenario {
    enum Read { case reading(PlugReading), error }

    private var reads: [Read]
    private(set) var readCount = 0
    private(set) var cuts = 0
    private(set) var shutdownRequests = 0
    private(set) var steps: [SafeShutdown.Step] = []

    var helperStatusError: Error?
    var shutdownError: Error?
    var dryRun = false
    var cutError: Error?

    init(_ reads: [Read]) { self.reads = reads }

    func nextRead() throws -> PlugReading {
        readCount += 1
        let read = reads.count > 1 ? reads.removeFirst() : reads[0]
        switch read {
        case .reading(let reading): return reading
        case .error: throw HomeAssistantError.http(status: 500, message: nil)
        }
    }

    func status() throws -> PCHelperStatus {
        if let helperStatusError { throw helperStatusError }
        return PCHelperStatus(hostname: "PC", version: "1.0.0", shutdownPending: false, dryRun: dryRun)
    }

    func shutdown() throws -> PCHelperShutdownResult {
        shutdownRequests += 1
        if let shutdownError { throw shutdownError }
        return PCHelperShutdownResult(accepted: true, dryRun: dryRun, alreadyPending: false)
    }

    func cut() throws {
        cuts += 1
        if let cutError { throw cutError }
    }

    func record(_ step: SafeShutdown.Step) { steps.append(step) }

    func set(statusError: Error? = nil, shutdownError: Error? = nil, cutError: Error? = nil, dryRun: Bool = false) {
        helperStatusError = statusError
        self.shutdownError = shutdownError
        self.cutError = cutError
        self.dryRun = dryRun
    }

    func dependencies(clock: TestClock) -> SafeShutdown.Dependencies {
        SafeShutdown.Dependencies(
            readPlug: { try await self.nextRead() },
            helperStatus: { try await self.status() },
            requestShutdown: { try await self.shutdown() },
            cutPower: { try await self.cut() },
            sleep: { duration in
                try Task.checkCancellation()
                clock.advance(by: TimeInterval(duration.components.seconds))
            },
            now: { clock.now() }
        )
    }

    func run(settings: SafeShutdown.Settings = SafeShutdown.Settings()) async -> SafeShutdown.Result {
        await SafeShutdown.run(dependencies(clock: TestClock(Fixtures.start)), settings: settings) { step in
            await self.record(step)
        }
    }
}

private func plug(on: Bool = true, watts: Double?) -> Scenario.Read {
    var reading = PlugReading()
    reading.isOn = on
    reading.powerWatts = watts
    return .reading(reading)
}

@Suite struct SafeShutdownTests {
    @Test func shutsDownThenCutsAfterTwoStandbyReadings() async {
        let s = Scenario([plug(watts: 112), plug(watts: 60), plug(watts: 3), plug(watts: 2), plug(watts: 2)])
        let result = await s.run()

        #expect(result == .poweredOff)
        #expect(await s.shutdownRequests == 1)
        #expect(await s.cuts == 1)
        let steps = await s.steps
        #expect(steps.first == .checkingPlug)
        #expect(steps.contains(.checkingHelper))
        #expect(steps.contains(.askingWindows))
        #expect(steps.contains(.waitingForPC(watts: 60)))
        #expect(steps.suffix(2) == [.cuttingPower, .finished(.poweredOff)])
    }

    @Test func helperUnreachableNeverCuts() async {
        let s = Scenario([plug(watts: 110)])
        await s.set(statusError: PCHelperError.unreachable(.timedOut))
        let result = await s.run()

        #expect(result == .failed(.helperUnreachable(.timedOut)))
        #expect(await s.shutdownRequests == 0)
        #expect(await s.cuts == 0)
    }

    @Test func wrongTokenNeverCuts() async {
        let s = Scenario([plug(watts: 110)])
        await s.set(statusError: PCHelperError.unauthorized)
        #expect(await s.run() == .failed(.helperUnauthorized))
        #expect(await s.shutdownRequests == 0)
        #expect(await s.cuts == 0)
    }

    @Test func windowsRefusingNeverCuts() async {
        let s = Scenario([plug(watts: 110)])
        await s.set(shutdownError: PCHelperError.http(status: 500, message: "Access is denied."))
        #expect(await s.run() == .failed(.windowsRefused("Access is denied.")))
        #expect(await s.cuts == 0)
    }

    @Test func pcThatKeepsRunningTimesOutWithoutCutting() async {
        let s = Scenario([plug(watts: 110), plug(watts: 108)])
        let result = await s.run()

        #expect(result == .failed(.pcStillRunning(watts: 108, helperDryRun: false)))
        #expect(await s.cuts == 0)
        // 180 s at 5 s per reading: the initial read plus 36 polls.
        #expect(await s.readCount == 37)
    }

    @Test func dryRunTimesOutAndSaysSo() async {
        let s = Scenario([plug(watts: 110)])
        await s.set(dryRun: true)
        #expect(await s.run() == .failed(.pcStillRunning(watts: 110, helperDryRun: true)))
        #expect(await s.shutdownRequests == 1)
        #expect(await s.cuts == 0)
    }

    @Test func oneLowReadingIsNotEnough() async {
        // A dip to 4 W then back up (e.g. a reboot) must not count.
        let s = Scenario([plug(watts: 110), plug(watts: 4), plug(watts: 95), plug(watts: 100)])
        #expect(await s.run() == .failed(.pcStillRunning(watts: 100, helperDryRun: false)))
        #expect(await s.cuts == 0)
    }

    @Test func finalReadingMustStillBeStandby() async {
        // Two standby readings, but the fresh one right before the cut shows load again.
        let s = Scenario([plug(watts: 110), plug(watts: 3), plug(watts: 3), plug(watts: 90)])
        #expect(await s.run() == .failed(.pcStillRunning(watts: 90, helperDryRun: false)))
        #expect(await s.cuts == 0)
    }

    @Test func readErrorsWhileWaitingAreRetried() async {
        let s = Scenario([plug(watts: 110), .error, plug(watts: 3), .error, plug(watts: 2), plug(watts: 2)])
        #expect(await s.run() == .poweredOff)
        #expect(await s.cuts == 1)
    }

    @Test func unreadablePlugAtTheStartStopsEverything() async {
        let s = Scenario([.error])
        let result = await s.run()
        guard case .failed(.plugUnreadable) = result else {
            Issue.record("Expected plugUnreadable, got \(result)")
            return
        }
        #expect(await s.shutdownRequests == 0)
        #expect(await s.cuts == 0)
    }

    @Test func unreadablePlugBeforeTheCutDoesNotCut() async {
        let s = Scenario([plug(watts: 110), plug(watts: 3), plug(watts: 3), .error])
        guard case .failed(.plugUnreadable) = await s.run() else {
            Issue.record("Expected plugUnreadable")
            return
        }
        #expect(await s.cuts == 0)
    }

    @Test func plugAlreadyOffIsDone() async {
        let s = Scenario([plug(on: false, watts: 0)])
        #expect(await s.run() == .alreadyOff)
        #expect(await s.shutdownRequests == 0)
        #expect(await s.cuts == 0)
    }

    @Test func plugSwitchedOffElsewhereWhileWaiting() async {
        let s = Scenario([plug(watts: 110), plug(watts: 80), plug(on: false, watts: 0)])
        #expect(await s.run() == .alreadyOff)
        #expect(await s.cuts == 0)
    }

    @Test func pcAlreadyInStandbySkipsTheHelper() async {
        let s = Scenario([plug(watts: 2)])
        await s.set(statusError: PCHelperError.unreachable(.cannotFindHost))
        #expect(await s.run() == .poweredOff)
        #expect(await s.shutdownRequests == 0)
        #expect(await s.cuts == 1)
    }

    @Test func unknownWattageNeverCuts() async {
        // No power reading at all: we can't tell the PC is off, so never cut.
        let s = Scenario([plug(watts: nil)])
        #expect(await s.run() == .failed(.pcStillRunning(watts: nil, helperDryRun: false)))
        #expect(await s.cuts == 0)
    }

    @Test func failedCutIsReported() async {
        let s = Scenario([plug(watts: 2)])
        await s.set(cutError: HomeAssistantError.plug("refused"))
        #expect(await s.run() == .failed(.cutFailed("The plug didn't do that: refused")))
    }

    /// Once the plug was told to switch off, the result must say what really happened.
    @Test func cancellingDuringTheCutStillReportsIt() async {
        let s = Scenario([plug(watts: 2)])
        var dependencies = await s.dependencies(clock: TestClock(Fixtures.start))
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        dependencies.cutPower = {
            start.yield()
            try await Task.sleep(for: .milliseconds(50))
            try await s.cut()
        }
        let task = Task { [dependencies] in await SafeShutdown.run(dependencies) }
        for await _ in started { break }
        task.cancel()
        #expect(await task.value == .poweredOff)
        #expect(await s.cuts == 1)
    }

    @Test func cancellingNeverCuts() async {
        let s = Scenario([plug(watts: 110), plug(watts: 3)])
        let clock = TestClock(Fixtures.start)
        let task = Task {
            await SafeShutdown.run(await s.dependencies(clock: clock))
        }
        task.cancel()
        let result = await task.value
        #expect(result == .failed(.cancelled))
        #expect(await s.cuts == 0)
    }
}

@Suite struct PCHelperClientTests {
    let config = PCHelperConfig(url: URL(string: "https://pc.example.ts.net")!, token: "tok-123")!

    @Test func statusSendsTheTokenAndDecodes() async throws {
        let transport = MockTransport(json: ["/v1/status": [
            #"{"hostname":"GAMING-PC","bootTime":"2026-12-14T09:12:33.1234567+01:00","version":"1.0.0","shutdownPending":false,"dryRun":true}"#,
        ]])
        let status = try await PCHelperClient(config: config, transport: transport).status()

        #expect(status.hostname == "GAMING-PC")
        #expect(status.dryRun)
        #expect(!status.shutdownPending)
        #expect(status.bootTime == Date(timeIntervalSince1970: 1_797_235_953))
        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://pc.example.ts.net/v1/status")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok-123")
    }

    @Test func shutdownPosts() async throws {
        let transport = MockTransport(json: ["/v1/shutdown": [#"{"accepted":true,"dryRun":false,"alreadyPending":false}"#]])
        let result = try await PCHelperClient(config: config, transport: transport).shutdown()
        #expect(result == PCHelperShutdownResult(accepted: true, dryRun: false, alreadyPending: false))
        #expect(await transport.requests.first?.httpMethod == "POST")
    }

    @Test func mapsErrors() async throws {
        let transport = MockTransport([
            "/v1/status": [.init(status: 401, json: #"{"error":"unauthorized"}"#)],
            "/v1/shutdown": [.init(status: 500, json: #"{"error":"Access is denied."}"#)],
        ])
        let client = PCHelperClient(config: config, transport: transport)
        await #expect(throws: PCHelperError.unauthorized) { try await client.status() }
        await #expect(throws: PCHelperError.http(status: 500, message: "Access is denied.")) { try await client.shutdown() }
    }

    @Test func unreachableHelper() async {
        let client = PCHelperClient(config: config, transport: MockTransport(json: [:]))
        await #expect(throws: PCHelperError.unreachable(.unsupportedURL)) { try await client.status() }
    }

    @Test func garbageIsABadResponse() async {
        let transport = MockTransport(json: ["/v1/status": ["<html>"]])
        await #expect(throws: PCHelperError.badResponse) {
            try await PCHelperClient(config: config, transport: transport).status()
        }
    }
}

@Suite struct PCHelperConfigTests {
    @Test func parsesThePairingLink() throws {
        let link = try #require(URL(string: "ohm://pair-helper?url=https%3A%2F%2Fpc.example.ts.net&token=abc-_123"))
        let config = try #require(PCHelperConfig(pairingURL: link))
        #expect(config.url.absoluteString == "https://pc.example.ts.net")
        #expect(config.token == "abc-_123")
        #expect(config.host == "pc.example.ts.net")
    }

    @Test(arguments: [
        "ohm://pair-helper?url=http%3A%2F%2Fpc.example.ts.net&token=abc",  // not https
        "ohm://pair-helper?url=https%3A%2F%2Fpc.example.ts.net",           // no token
        "ohm://pair-helper?url=https%3A%2F%2Fpc.example.ts.net&token=",    // empty token
        "ohm://other?url=https%3A%2F%2Fpc.example.ts.net&token=abc",       // wrong host
        "https://pair-helper?url=https%3A%2F%2Fpc.example.ts.net&token=a", // wrong scheme
        "ohm://pair-helper?url=https%3A%2F%2Fpc.example.ts.net%2Fv1&token=abc", // has a path
    ])
    func rejectsBadLinks(_ text: String) throws {
        #expect(PCHelperConfig(pairingURL: try #require(URL(string: text))) == nil)
    }

    @Test func typedAddressGetsHttpsAndLosesTrailingSlash() throws {
        let config = try #require(PCHelperConfig(address: "  pc.example.ts.net/ ", token: " abc \n"))
        #expect(config.url.absoluteString == "https://pc.example.ts.net")
        #expect(config.token == "abc")
        #expect(PCHelperConfig(address: "http://pc.example.ts.net", token: "abc") == nil)
        #expect(PCHelperConfig(address: "pc.example.ts.net", token: "a b") == nil)
    }

    @Test func roundTripsThroughJSON() throws {
        let config = try #require(PCHelperConfig(address: "pc.example.ts.net", token: "abc"))
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(PCHelperConfig.self, from: data) == config)
    }
}
