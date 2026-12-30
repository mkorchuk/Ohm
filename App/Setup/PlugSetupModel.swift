import Foundation
import Observation
import OhmKit

/// Drives the "Set Up a New Plug" screens. The work itself is `PlugSetup` in OhmKit.
@Observable
final class PlugSetupModel {
    enum Phase: Equatable {
        case find, wifi, details, progress
        case done(DiscoveredPlug)
    }

    let scanner = PlugScanner()
    private(set) var phase = Phase.find

    /// The plug being checked or set up.
    private(set) var chosen: PlugScanner.FoundPlug?
    private(set) var isBusy = false
    private(set) var error: String?

    private(set) var networks: [WiFiNetwork] = []
    private(set) var isScanningWiFi = false
    private(set) var wifiScanError: String?

    var ssid = ""
    var wifiPassword = ""
    var name = ""
    var plugPassword = PlugPassword.suggested()

    /// The step that runs now, or that failed.
    private(set) var step: PlugSetup.Step?
    private(set) var failedOnWiFi = false

    private let client: HomeAssistantClient
    @ObservationIgnored private var setup: PlugSetup?
    @ObservationIgnored private var link: PlugRPC?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(client: HomeAssistantClient) {
        self.client = client
    }

    var isRunning: Bool { phase == .progress && isBusy }

    // MARK: Find

    func choose(_ plug: PlugScanner.FoundPlug) {
        guard !isBusy, let channel = scanner.channel(for: plug) else { return }
        chosen = plug
        error = nil
        step = nil
        scanner.stop() // Scanning slows the connection down.
        let link = PlugRPC(channel: channel)
        let setup = PlugSetup(link: link, client: client) { password, mac in
            try await PlugPasswordStore.save(password, mac: mac)
        }
        self.link = link
        self.setup = setup
        start {
            do {
                try await setup.inspect()
                self.phase = .wifi
            } catch {
                await link.close()
                self.chosen = nil
                self.report(error)
                self.scanner.start()
            }
        }
    }

    // MARK: Wi-Fi

    func scanWiFi() async {
        guard let setup, !isScanningWiFi else { return }
        isScanningWiFi = true
        wifiScanError = nil
        defer { isScanningWiFi = false }
        do {
            networks = try await setup.networks()
        } catch is CancellationError {
        } catch {
            wifiScanError = error.localizedDescription
        }
    }

    func continueFromWiFi() {
        // After a failed try the rest is already filled in, and the plug may have its password.
        if step == nil { phase = .details } else { run() }
    }

    func backToWiFi() {
        error = nil
        phase = .wifi
    }

    // MARK: Progress

    /// Starts, or picks up at the step that failed.
    func run() {
        guard let setup, !isBusy else { return }
        phase = .progress
        error = nil
        failedOnWiFi = false
        step = step ?? .settings
        let plan = PlugSetup.Plan(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            wifi: WiFiCredentials(ssid: ssid, password: wifiPassword),
            plugPassword: plugPassword
        )
        start {
            let background = BackgroundTime(name: "Plug setup") { self.task?.cancel() }
            defer { background.end() }
            do {
                let plug = try await setup.run(plan) { step in
                    await MainActor.run { self.step = step }
                }
                self.phase = .done(plug)
            } catch {
                self.failedOnWiFi = (error as? PlugSetupError)?.isAboutWiFi == true
                self.report(error)
            }
        }
    }

    func cancel() { task?.cancel() }

    /// Back to the list of plugs, with nothing kept but what the user typed.
    func startOver() {
        guard !isBusy else { return }
        let link = link
        Task { await link?.close() }
        self.link = nil
        setup = nil
        chosen = nil
        error = nil
        step = nil
        // The last plug may already have this one.
        plugPassword = PlugPassword.suggested()
        phase = .find
        scanner.start()
    }

    /// The screen is gone: stop everything and hang up.
    func close() {
        scanner.stop()
        task?.cancel()
        let (task, link) = (task, link)
        Task {
            await task?.value
            await link?.close()
        }
    }

    private func start(_ work: @escaping () async -> Void) {
        isBusy = true
        task = Task {
            await work()
            isBusy = false
        }
    }

    private func report(_ error: Error) {
        self.error = error is CancellationError || Task.isCancelled ? "Stopped." : error.localizedDescription
    }
}
