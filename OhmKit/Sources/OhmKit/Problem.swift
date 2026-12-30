import Foundation

/// An error as the app shows it: one plain sentence, and the technical cause behind "Details".
///
/// Titles are for anyone at home, so they say "your home" and "your PC". Home Assistant, Tailscale,
/// tokens, addresses and error codes belong in `detail`.
public struct Problem: Equatable, Sendable {
    public var title: String
    public var detail: String?

    public init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    public init(_ error: Error) {
        let title = switch error {
        case let error as HomeAssistantError: error.title
        case let error as PlugScheduleError: error.title
        case let error as PlugSetupError: error.title
        case let error as PlugLinkError: error.title
        case let error as PCHelperError: Problem(SafeShutdown.failure(error, duringShutdown: false)).title
        default: "Something went wrong"
        }
        let detail = switch error {
        case let error as PCHelperError: Problem(SafeShutdown.failure(error, duringShutdown: false)).detail
        default: error.localizedDescription
        }
        self.init(title, detail: detail)
    }

    /// Doesn't say that the plug was left on: the app shows that separately, always in view.
    public init(_ failure: SafeShutdown.Failure) {
        switch failure {
        case .plugUnreadable(let detail):
            self.init("Can't reach the plug", detail: detail)
        case .helperUnreachable(let code):
            self.init("Can't reach your PC", detail: code == .timedOut
                ? "Ohm Helper didn't answer in time. Check that the PC is on and that Tailscale is connected here and on the PC."
                : "Check that Tailscale is connected here and on the PC, and that the Ohm Helper service is running.")
        case .helperUnauthorized:
            self.init("Your PC needs to be linked again", detail: "Ohm Helper rejected the token. Pair again from its icon in the PC's taskbar.")
        case .helperError(let detail):
            self.init("Your PC reported a problem", detail: "Ohm Helper answered with an error: \(detail)")
        case .windowsRefused(let detail):
            self.init("Windows didn't shut down", detail: "Windows refused: \(detail)")
        case .pcStillRunning(_, helperDryRun: true):
            self.init("This was only a test", detail: "Ohm Helper is in dry-run mode, so Windows kept running. That's the expected result.")
        case .pcStillRunning(let watts, helperDryRun: false):
            let draw = watts.map { " It still uses \($0.formatted(.number.precision(.fractionLength(0)))) W." } ?? ""
            self.init("Your PC is still on", detail: "Windows didn't finish shutting down. An app may be asking to save its work.\(draw)")
        case .cutFailed(let detail):
            self.init("Couldn't switch the plug off", detail: "The PC is off, but the plug didn't confirm. \(detail)")
        case .cancelled:
            self.init("Stopped waiting for your PC")
        }
    }
}

private extension HomeAssistantError {
    var title: String {
        switch self {
        case .unauthorized: "Your home didn't accept the connection"
        case .unreachable: "Can't reach your home"
        case .plugNotFound: "This plug isn't in your home anymore"
        case .plug: "The plug isn't responding"
        case .switchedMeanwhile(let isOn): "The plug was just switched \(isOn ? "on" : "off")"
        case .timerStillRunning: "The timer is still running"
        case .http: "Your home reported a problem"
        case .badResponse: "Your home sent an unexpected answer"
        }
    }
}

private extension PlugScheduleError {
    var title: String {
        switch self {
        case .full: "This plug can't hold more schedules"
        case .noTimeZone: "Choose at least one day to repeat"
        case .changedElsewhere: "This schedule has changed"
        }
    }
}

private extension PlugSetupError {
    var title: String {
        switch self {
        case .notASupportedPlug: "Ohm doesn't support this plug"
        case .alreadyHasPassword: "Reset this plug first"
        case .alreadyInHomeAssistant: "This plug is already in your home"
        case .oldEntryInHomeAssistant: "Your home still remembers this plug"
        case .wifiRejected(let ssid): "Check the password for “\(ssid)”"
        case .wifiTimedOut(let ssid): "The plug couldn't join “\(ssid)”"
        case .passwordNotSaved: "Couldn't save the plug's password"
        case .passwordNotSet: "Couldn't set the plug's password"
        case .homeAssistantCannotReachPlug: "Your home can't reach the plug"
        case .homeAssistantPasswordRejected, .homeAssistantRefused: "Couldn't add the plug to your home"
        case .notReadyInHomeAssistant: "The plug isn't ready yet"
        }
    }
}

private extension PlugLinkError {
    var title: String {
        switch self {
        case .bluetoothOff: "Bluetooth is off"
        case .disconnected: "Lost the connection to the plug"
        case .timedOut: "The plug isn't responding"
        case .setupClosed: "Unplug the plug and plug it back in"
        case .badResponse: "The plug sent an unexpected answer"
        case .refused: "The plug couldn't do that"
        }
    }
}
