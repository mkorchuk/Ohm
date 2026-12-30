import OhmKit
import SwiftUI

// "Home" in the app is Home Assistant. Its address and access token are entered once, on a Mac, and
// reach the iPhone through iCloud Keychain, so the iPhone keeps the fields behind "Enter manually".
// After that, Settings shows only a status. `HomeConnectionView` has the rest, and opens after
// Face ID, Touch ID or the device passcode.

/// First-time setup: shown from the home screen and from Settings while Ohm isn't connected.
struct ConnectHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    /// True when presented as a sheet; a pushed page has a back button instead.
    var showsCancel = false
    let onConnected: () -> Void

    var body: some View {
        CardPage(title: "Connect Your Home") {
            #if os(iOS)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "macbook.and.iphone")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    Text("Set up Ohm on your Mac")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(palette.text)
                    Text("This device then connects by itself through iCloud.")
                        .font(.system(size: 16))
                        .foregroundStyle(palette.secondary)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for your Mac…")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.secondary)
                    }
                    .padding(.top, 8)
                }
            }
            NavigationLink { EnterHomeView() } label: {
                CardRow(title: "Enter manually", systemImage: "keyboard")
            }
            .buttonStyle(.plain)
            #else
            Text("Ohm works with Home Assistant. Enter its address and an access token once.")
                .font(.system(size: 15))
                .foregroundStyle(palette.secondary)
                .padding(.bottom, 6)
            HomeEntry {}
            #endif
        }
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        // The connection may arrive from another device while this is open.
        .livePolling(every: LivePoll.syncedConnection, id: 0) {
            model.syncFromKeychain()
            return nil
        }
        .onChange(of: model.isConfigured) { _, isConfigured in
            if isConfigured { onConnected() }
        }
    }
}

/// The locked page behind Settings → Home: check, change or drop the connection.
struct HomeConnectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Check: Equatable {
        case running
        case ok(version: String, plugs: Int)
        case failed(Problem)
    }

    @State private var check = Check.running
    @State private var confirmingDisconnect = false

    var body: some View {
        CardPage(title: "Home") {
            switch check {
            case .running:
                StatusCard(title: "Your home", detail: "Checking…", systemImage: "house.fill", state: .busy)
            case .ok(_, let plugs):
                StatusCard(
                    title: "Your home", detail: "Connected, \(plugs) plug\(plugs == 1 ? "" : "s") found",
                    systemImage: "house.fill", state: .good
                )
            case .failed(let problem):
                ProblemCard(problem: problem) { Task { await test() } }
            }

            DisclosureCard(title: "Connection info") {
                VStack(spacing: 10) {
                    DetailLine(name: "Address", value: model.connection?.host ?? "–")
                    DetailLine(name: "Access token", value: model.connection.map { "••••" + $0.token.suffix(4) } ?? "–")
                    if case .ok(let version, _) = check { DetailLine(name: "Home Assistant", value: version) }
                    if model.connectionSource == .devFile { DetailLine(name: "Source", value: "Debug file") }
                }
            }

            NavigationLink {
                EnterHomeView(address: model.connection?.url.absoluteString ?? "")
            } label: {
                #if os(iOS)
                CardRow(title: "Enter manually", systemImage: "keyboard")
                #else
                CardRow(title: "Change connection", systemImage: "keyboard")
                #endif
            }
            .buttonStyle(.plain)

            if model.connectionSource == .keychain {
                CardButton(title: "Disconnect", role: .destructive) { confirmingDisconnect = true }
                    .padding(.top, 18)
            }
        }
        .task(id: model.connection) { await test() }
        .confirmationDialog("Disconnect from your home?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { model.forgetConnection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ohm can't control your plugs until you connect again. Your other devices may disconnect too.")
        }
        .onChange(of: model.isConfigured) { _, isConfigured in
            if !isConfigured { dismiss() }
        }
    }

    private func test() async {
        guard let client = model.client else { return }
        check = .running
        do {
            let info = try await client.serverInfo()
            check = .ok(version: info.version, plugs: try await client.plugs().count)
        } catch {
            if !Task.isCancelled { check = .failed(Problem(error)) }
        }
    }
}

/// Address and token on a page of their own.
private struct EnterHomeView: View {
    @Environment(\.dismiss) private var dismiss
    var address = ""

    var body: some View {
        CardPage(title: "Enter Manually") {
            HomeEntry(address: address) { dismiss() }
        }
    }
}

/// "Connect" tries what was entered first, so an address or token that doesn't work never
/// reaches the Keychain.
private struct HomeEntry: View {
    @Environment(AppModel.self) private var model
    let onConnected: () -> Void

    @State private var address: String
    @State private var token = ""
    @State private var isConnecting = false
    @State private var problem: Problem?

    init(address: String = "", onConnected: @escaping () -> Void) {
        _address = State(initialValue: address)
        self.onConnected = onConnected
    }

    private var entered: HomeAssistantConfig? { HomeAssistantConfig(address: address, token: token) }

    var body: some View {
        ManualEntry(
            address: $address, token: $token,
            addressPrompt: "https://homeassistant.example.ts.net",
            action: "Connect", canSubmit: entered != nil, isBusy: isConnecting, problem: problem,
            submit: { Task { await connect() } }
        ) {
            Text("The address is the one you open Home Assistant with. For the token, open your profile there, then Security, and create a long-lived access token. It has to be an administrator's.")
        }
    }

    private func connect() async {
        guard let entered else { return }
        isConnecting = true
        problem = nil
        defer { isConnecting = false }
        do {
            // Listing plugs needs an administrator, so this checks the token's rights too.
            _ = try await HomeAssistantClient(config: entered).plugs()
        } catch {
            problem = Problem(error)
            return
        }
        do {
            try model.saveConnection(entered)
        } catch {
            problem = .notSaved
            return
        }
        token = ""
        onConnected()
    }
}

extension Problem {
    static let notSaved = Problem("Couldn't save the connection", detail: "The Keychain didn't accept it. Try again.")
}
