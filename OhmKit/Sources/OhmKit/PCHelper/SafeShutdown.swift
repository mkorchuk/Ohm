import Foundation

/// "Turn PC off": ask Windows to shut down through the helper, wait until the plug
/// measures standby draw, and only then switch the plug off.
///
/// The one rule: **`cutPower` runs only right after a fresh reading shows the plug on and in standby.**
/// Every failure, timeout or cancellation leaves the plug on.
public enum SafeShutdown {
    public enum Step: Equatable, Sendable {
        case checkingPlug
        case checkingHelper
        case askingWindows
        /// Windows is shutting down; the latest wattage the plug reported.
        case waitingForPC(watts: Double?)
        case cuttingPower
        case finished(Result)

        public var isFinished: Bool {
            if case .finished = self { true } else { false }
        }
    }

    public enum Result: Equatable, Sendable {
        /// The PC shut down and the plug is now off.
        case poweredOff
        /// The plug was already off (before we started, or someone switched it off meanwhile).
        case alreadyOff
        case failed(Failure)
    }

    /// Why the flow stopped. In every case the plug was left on.
    public enum Failure: Equatable, Sendable {
        case plugUnreadable(String)
        case helperUnreachable(URLError.Code)
        case helperUnauthorized
        case helperError(String)
        /// The helper answered, but Windows refused to start a shutdown.
        case windowsRefused(String)
        /// The PC still drew load when time ran out: an app may be blocking the shutdown,
        /// or the helper is in dry-run mode.
        case pcStillRunning(watts: Double?, helperDryRun: Bool)
        /// The PC is off, but switching the plug off failed.
        case cutFailed(String)
        case cancelled
    }

    public struct Settings: Sendable {
        public var pollInterval: Duration = .seconds(5)
        public var timeout: TimeInterval = 180
        /// Standby readings needed in a row before cutting.
        public var requiredStandbyReadings = 2
        /// Same threshold `ComputerPowerState` uses for "running".
        public var runningThresholdWatts: Double = 15

        public init() {}
    }

    public struct Dependencies: Sendable {
        public var readPlug: @Sendable () async throws -> PlugReading
        public var helperStatus: @Sendable () async throws -> PCHelperStatus
        public var requestShutdown: @Sendable () async throws -> PCHelperShutdownResult
        public var cutPower: @Sendable () async throws -> Void
        public var sleep: @Sendable (Duration) async throws -> Void
        public var now: @Sendable () -> Date

        public init(
            readPlug: @escaping @Sendable () async throws -> PlugReading,
            helperStatus: @escaping @Sendable () async throws -> PCHelperStatus,
            requestShutdown: @escaping @Sendable () async throws -> PCHelperShutdownResult,
            cutPower: @escaping @Sendable () async throws -> Void,
            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
            now: @escaping @Sendable () -> Date = { Date() }
        ) {
            self.readPlug = readPlug
            self.helperStatus = helperStatus
            self.requestShutdown = requestShutdown
            self.cutPower = cutPower
            self.sleep = sleep
            self.now = now
        }
    }

    /// Runs the whole flow, reporting each step, and returns how it ended.
    @discardableResult
    public static func run(
        _ deps: Dependencies,
        settings: Settings = Settings(),
        progress: @escaping @Sendable (Step) async -> Void = { _ in }
    ) async -> Result {
        let result = await perform(deps, settings: settings, progress: progress)
        await progress(.finished(result))
        return result
    }

    private static func perform(
        _ deps: Dependencies,
        settings: Settings,
        progress: @Sendable (Step) async -> Void
    ) async -> Result {
        func isStandby(_ reading: PlugReading) -> Bool {
            ComputerPowerState(reading: reading, runningThresholdWatts: settings.runningThresholdWatts) == .standby
        }

        // 1. Where are we starting from?
        await progress(.checkingPlug)
        let initial: PlugReading
        do {
            initial = try await deps.readPlug()
        } catch {
            return .failed(Task.isCancelled ? .cancelled : .plugUnreadable(describe(error)))
        }
        switch initial.isOn {
        case false?: return .alreadyOff
        case nil: return .failed(.plugUnreadable("The plug didn't report its switch state."))
        case true?: break
        }

        if !isStandby(initial) {
            // 2. Make sure the helper answers before asking Windows for anything.
            await progress(.checkingHelper)
            let status: PCHelperStatus
            do {
                status = try await deps.helperStatus()
            } catch {
                return .failed(failure(error, duringShutdown: false))
            }
            if Task.isCancelled { return .failed(.cancelled) }

            // 3. Ask Windows to shut down.
            await progress(.askingWindows)
            let answer: PCHelperShutdownResult
            do {
                answer = try await deps.requestShutdown()
            } catch {
                return .failed(failure(error, duringShutdown: true))
            }
            let dryRun = status.dryRun || answer.dryRun

            // 4. Wait for the draw to fall to standby, several readings in a row.
            let deadline = deps.now().addingTimeInterval(settings.timeout)
            var lastWatts = initial.powerWatts
            var standbyStreak = 0
            await progress(.waitingForPC(watts: lastWatts))
            while standbyStreak < settings.requiredStandbyReadings {
                if deps.now() >= deadline {
                    return .failed(.pcStillRunning(watts: lastWatts, helperDryRun: dryRun))
                }
                do {
                    try await deps.sleep(settings.pollInterval)
                } catch {
                    return .failed(.cancelled)
                }
                if Task.isCancelled { return .failed(.cancelled) }

                // A failed read tells us nothing: keep the streak as it is and try again.
                guard let reading = try? await deps.readPlug() else { continue }
                if reading.isOn == false { return .alreadyOff }
                lastWatts = reading.powerWatts
                standbyStreak = isStandby(reading) ? standbyStreak + 1 : 0
                await progress(.waitingForPC(watts: lastWatts))
            }
        }

        // 5. Cut, but only on a fresh reading that still shows standby.
        await progress(.cuttingPower)
        if Task.isCancelled { return .failed(.cancelled) }
        let final: PlugReading
        do {
            final = try await deps.readPlug()
        } catch {
            return .failed(Task.isCancelled ? .cancelled : .plugUnreadable(describe(error)))
        }
        if final.isOn == false { return .alreadyOff }
        guard final.isOn == true, isStandby(final) else {
            return .failed(.pcStillRunning(watts: final.powerWatts, helperDryRun: false))
        }
        if Task.isCancelled { return .failed(.cancelled) }
        do {
            try await deps.cutPower()
        } catch {
            return .failed(.cutFailed(describe(error)))
        }
        return .poweredOff
    }

    static func failure(_ error: Error, duringShutdown: Bool) -> Failure {
        if Task.isCancelled || error is CancellationError { return .cancelled }
        switch error {
        case PCHelperError.unauthorized:
            return .helperUnauthorized
        case PCHelperError.unreachable(let code):
            return code == .cancelled ? .cancelled : .helperUnreachable(code)
        case PCHelperError.http(let status, let message):
            let text = message ?? "HTTP \(status)"
            return duringShutdown && status >= 500 ? .windowsRefused(text) : .helperError(text)
        case PCHelperError.badResponse:
            return .helperError("The helper sent an unexpected answer.")
        default:
            return .helperError(describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case TuyaError.api(let code, let message): "Tuya error \(code): \(message)"
        case TuyaError.http(let status): "HTTP \(status)"
        case TuyaError.commandRejected: "The plug rejected the command."
        default: error.localizedDescription
        }
    }
}
