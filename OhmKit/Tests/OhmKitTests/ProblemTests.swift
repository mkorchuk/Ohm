import Foundation
import Testing
@testable import OhmKit

/// Titles are read by people who don't know how the home is set up; the cause is in the detail.
struct ProblemTests {
    static let errors: [any Error] = [
        HomeAssistantError.unauthorized, HomeAssistantError.unreachable(.timedOut), HomeAssistantError.unreachable(.cannotFindHost),
        HomeAssistantError.plugNotFound, HomeAssistantError.plug("HTTP 500"), HomeAssistantError.switchedMeanwhile(isOn: true),
        HomeAssistantError.timerStillRunning, HomeAssistantError.http(status: 502, message: nil), HomeAssistantError.badResponse,
        PlugScheduleError.full, PlugScheduleError.noTimeZone, PlugScheduleError.changedElsewhere,
        PlugSetupError.notASupportedPlug, PlugSetupError.alreadyHasPassword, PlugSetupError.alreadyInHomeAssistant,
        PlugSetupError.oldEntryInHomeAssistant, PlugSetupError.wifiRejected(ssid: "Cafe"), PlugSetupError.wifiTimedOut(ssid: "Cafe"),
        PlugSetupError.passwordNotSaved, PlugSetupError.passwordNotSet,
        PlugSetupError.homeAssistantCannotReachPlug(address: "192.0.2.7"), PlugSetupError.homeAssistantPasswordRejected,
        PlugSetupError.homeAssistantRefused("cannot_connect"), PlugSetupError.notReadyInHomeAssistant,
        PlugLinkError.bluetoothOff, PlugLinkError.disconnected, PlugLinkError.timedOut, PlugLinkError.setupClosed,
        PlugLinkError.badResponse, PlugLinkError.refused(method: "Sys.SetConfig", code: -103, message: nil),
        PCHelperError.unauthorized, PCHelperError.unreachable(.timedOut), PCHelperError.http(status: 500, message: nil), PCHelperError.badResponse,
    ]

    static let failures: [SafeShutdown.Failure] = [
        .plugUnreadable("HTTP 500"), .helperUnreachable(.timedOut), .helperUnreachable(.cannotFindHost), .helperUnauthorized,
        .helperError("HTTP 500"), .windowsRefused("HTTP 500"), .pcStillRunning(watts: 96, helperDryRun: false),
        .pcStillRunning(watts: 96, helperDryRun: true), .cutFailed("HTTP 500"), .cancelled,
    ]

    @Test func titlesAreShortAndFreeOfTechnicalTerms() {
        let problems = Self.errors.map { Problem($0) } + Self.failures.map { Problem($0) }
        for problem in problems {
            #expect(problem.title.count <= 45, "\(problem.title)")
            for term in ["Home Assistant", "Tailscale", "token", "HTTP", "Helper", "mini PC", "192.", "Sys.", "cannot_connect", "dry"] {
                #expect(!problem.title.localizedCaseInsensitiveContains(term), "\(problem.title)")
            }
        }
    }

    @Test func theCauseIsKeptInTheDetail() {
        #expect(Problem(HomeAssistantError.unreachable(.cannotFindHost)).detail?.contains("Tailscale") == true)
        #expect(Problem(HomeAssistantError.http(status: 502, message: nil)).detail?.contains("HTTP 502") == true)
        #expect(Problem(PCHelperError.unauthorized) == Problem(SafeShutdown.Failure.helperUnauthorized))
        #expect(Problem(SafeShutdown.Failure.pcStillRunning(watts: 96, helperDryRun: false)).detail?.contains("96 W") == true)
        for error in Self.errors { #expect(Problem(error).detail?.isEmpty == false) }
    }

    @Test func unknownErrorsStillSayWhatHappened() {
        let error = CocoaError(.fileWriteUnknown)
        #expect(Problem(error) == Problem("Something went wrong", detail: error.localizedDescription))
    }
}
