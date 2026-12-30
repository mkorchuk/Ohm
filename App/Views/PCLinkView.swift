import OhmKit
import SwiftUI

/// Links a plug to Ohm Helper on the PC it powers, so Ohm can shut that PC down safely.
///
/// The address and token come from the PC. On iPhone its QR code fills them in, so the fields
/// are behind "Enter manually".
struct PCLinkView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    let device: SmartDevice

    private enum Check: Equatable {
        case running
        case ok(PCHelperStatus)
        case failed(Problem)
    }

    @State private var check = Check.running
    @State private var saveProblem: Problem?

    private var linked: PCHelperConfig? { app.helper(for: device) }

    var body: some View {
        CardPage(title: "Your PC") {
            if let linked { linkedCards(linked) } else { unlinkedCards }
        }
        .task(id: linked) { await test() }
    }

    // MARK: Linked

    @ViewBuilder private func linkedCards(_ linked: PCHelperConfig) -> some View {
        switch check {
        case .running:
            StatusCard(title: "Your PC", detail: "Checking…", systemImage: "desktopcomputer", state: .busy)
        case .ok(let status):
            StatusCard(
                title: status.hostname, detail: "Linked. Ohm can shut it down safely.",
                systemImage: "desktopcomputer", state: .good
            )
            if status.dryRun {
                Card(radius: 24, padding: 16) { CautionNote("Test mode is on, so this PC won't really shut down.") }
            }
        case .failed(let problem):
            ProblemCard(problem: problem) { Task { await test() } }
        }

        DisclosureCard(title: "Start your PC with the plug") {
            Text("Once, in your PC's BIOS settings: set “Restore on AC Power Loss” to “Power On”. It's often under Power or Advanced.")
        }
        DisclosureCard(title: "Connection info") {
            VStack(spacing: 10) {
                DetailLine(name: "Address", value: linked.host)
                if case .ok(let status) = check { DetailLine(name: "Ohm Helper", value: status.version) }
                if app.helperSource(for: device) == .devFile { DetailLine(name: "Source", value: "Debug file") }
            }
        }
        #if os(macOS)
        NavigationLink { EnterPCView(device: device) } label: {
            CardRow(title: "Change connection", systemImage: "keyboard")
        }
        .buttonStyle(.plain)
        #endif

        if app.helperSource(for: device) == .keychain {
            CardButton(title: "Unlink PC", role: .destructive) { app.removeHelper(for: device) }
                .padding(.top, 18)
        }
    }

    // MARK: Not linked

    @ViewBuilder private var unlinkedCards: some View {
        if !app.unassignedHelpers.isEmpty {
            CardHeading("From your previous plug")
            ForEach(app.unassignedHelpers, id: \.self) { config in
                CardButton(title: "Use \(config.host)") { assign(config) }
            }
            Text("Only if this plug now powers that PC.")
                .font(.footnote)
                .foregroundStyle(palette.secondary)
                .padding(.leading, 4)
        }
        if let saveProblem { ProblemCard(problem: saveProblem) }

        #if os(iOS)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Text("Link your PC")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.text)
                Text("Ohm can then shut it down safely before switching the plug off.")
                    .font(.system(size: 16))
                    .foregroundStyle(palette.secondary)
                step(1, "On your PC, double-click the Ω icon in the taskbar.")
                step(2, "Scan the code with your Camera app.")
                step(3, "Open the link, then choose this plug.")
            }
        }
        NavigationLink { EnterPCView(device: device) } label: {
            CardRow(title: "Enter manually", systemImage: "keyboard")
        }
        .buttonStyle(.plain)
        #else
        Text("Ohm can then shut it down safely before switching the plug off.")
            .font(.system(size: 15))
            .foregroundStyle(palette.secondary)
            .padding(.bottom, 6)
        PCEntry(device: device) {}
        #endif
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.accent)
                .frame(width: 28, height: 28)
                .background(palette.accentSoft, in: .circle)
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func assign(_ config: PCHelperConfig) {
        do {
            try app.assign(config, to: device)
            saveProblem = nil
        } catch {
            saveProblem = .notSaved
        }
    }

    private func test() async {
        guard let linked else { return }
        check = .running
        do {
            check = .ok(try await PCHelperClient(config: linked).status())
        } catch {
            if !Task.isCancelled { check = .failed(Problem(error)) }
        }
    }
}

/// The PC's address and token on a page of their own.
private struct EnterPCView: View {
    @Environment(\.dismiss) private var dismiss
    let device: SmartDevice

    var body: some View {
        CardPage(title: "Enter Manually") {
            PCEntry(device: device) { dismiss() }
        }
    }
}

private struct PCEntry: View {
    @Environment(AppModel.self) private var app
    let device: SmartDevice
    let onLinked: () -> Void

    @State private var address = ""
    @State private var token = ""
    @State private var problem: Problem?

    private var entered: PCHelperConfig? { PCHelperConfig(address: address, token: token) }

    var body: some View {
        ManualEntry(
            address: $address, token: $token,
            addressPrompt: "https://your-pc.example.ts.net",
            action: "Link PC", canSubmit: entered != nil, problem: problem, submit: link
        ) {
            Text("On your PC, double-click the Ω icon in the taskbar. The window shows both.")
        }
        .onAppear {
            if address.isEmpty, let linked = app.helper(for: device) { address = linked.url.absoluteString }
        }
    }

    private func link() {
        guard let entered else { return }
        do {
            try app.setHelper(entered, for: device)
            token = ""
            onLinked()
        } catch {
            problem = .notSaved
        }
    }
}

/// Shown when Ohm opens an `ohm://pair-helper` link: pick which plug powers that PC.
struct PairHelperSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let config: PCHelperConfig

    @State private var selection: String?
    @State private var problem: Problem?

    private var candidates: [SmartDevice] {
        app.devices.filter { $0.powersPC && $0.capabilities.isSuperset(of: [.switchable, .metering]) }
    }

    var body: some View {
        NavigationStack {
            CardPage(title: "Link Your PC") {
                if candidates.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Add the PC's plug first")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(palette.text)
                            Text("Turn on “Powers a PC” in its settings, then scan the code again.")
                                .font(.system(size: 15))
                                .foregroundStyle(palette.secondary)
                        }
                    }
                } else {
                    Text("Which plug powers this PC?")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(palette.text)
                        .padding(.bottom, 6)
                    ForEach(candidates) { plugRow($0) }
                }
                if let problem { ProblemCard(problem: problem) }
                DisclosureCard(title: "Connection info") { DetailLine(name: "Address", value: config.host) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Link") { link() }
                        .disabled(selection == nil)
                }
            }
            .onAppear {
                if candidates.count == 1 { selection = candidates[0].id }
            }
        }
    }

    private func plugRow(_ device: SmartDevice) -> some View {
        let isSelected = selection == device.id
        return Button { selection = device.id } label: {
            Card(radius: 24, padding: 20) {
                HStack {
                    Text(device.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.text)
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(isSelected ? palette.accent : palette.dashed)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func link() {
        guard let selection, let device = candidates.first(where: { $0.id == selection }) else { return }
        do {
            try app.setHelper(config, for: device)
            dismiss()
        } catch {
            problem = .notSaved
        }
    }
}
