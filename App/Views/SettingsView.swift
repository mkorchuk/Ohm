import OhmKit
import SwiftUI

/// The home's connection, one page per device, and the theme.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var showingConnect = false
    @State private var showingHome = false

    var body: some View {
        NavigationStack {
            CardPage(title: "Settings") {
                Button(action: openHome) { homeCard }
                    .buttonStyle(.plain)

                if !model.devices.isEmpty {
                    CardHeading("Devices")
                    ForEach(model.devices) { device in
                        NavigationLink {
                            DeviceSettingsView(device: device)
                        } label: {
                            CardRow(title: device.name, detail: detail(for: device), systemImage: "powerplug.fill")
                        }
                        .buttonStyle(.plain)
                    }
                }

                CardHeading("Appearance")
                AppearancePicker()

                Text("Ohm \(Self.version)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
            }
            .navigationDestination(isPresented: $showingConnect) {
                ConnectHomeView { showingConnect = false }
            }
            .navigationDestination(isPresented: $showingHome) { HomeConnectionView() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var homeCard: some View {
        let count = model.devices.count
        let (detail, state): (String, StatusCard.State) =
            if !model.isConfigured { ("Not connected yet", .off) }
            else if let problem = model.readingsError { (problem.title, .bad) }
            else if count == 0 { ("Connected", .good) }
            else { ("Connected, \(count) plug\(count == 1 ? "" : "s")", .good) }
        return StatusCard(title: "Home", detail: detail, systemImage: "house.fill", state: state, showsChevron: true)
    }

    private func detail(for device: SmartDevice) -> String? {
        guard device.powersPC else { return nil }
        return model.helper(for: device) == nil ? "PC not linked" : "PC linked"
    }

    /// Connecting needs no unlock (there's nothing to see yet); the connection's page does, every time.
    private func openHome() {
        guard model.isConfigured else {
            showingConnect = true
            return
        }
        Task {
            if await OwnerAuthentication.unlock(reason: "Show your home's connection") { showingHome = true }
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

/// System, Light and Dark as small pictures of the home screen.
private struct AppearancePicker: View {
    @Environment(ThemeController.self) private var theme
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Appearance.allCases) { appearance in
                let isSelected = theme.appearance == appearance
                Button {
                    theme.switchTo(appearance, from: nil, reduceMotion: reduceMotion)
                } label: {
                    VStack(spacing: 10) {
                        preview(appearance)
                            .frame(height: 92)
                            .clipShape(.rect(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.muted) }
                        Text(appearance.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSelected ? palette.accent : palette.text)
                    }
                    .padding(10)
                    .background(palette.surface, in: .rect(cornerRadius: 24))
                    .overlay {
                        if isSelected { RoundedRectangle(cornerRadius: 24).strokeBorder(palette.accent, lineWidth: 2) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appearance.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: theme.appearance)
    }

    @ViewBuilder private func preview(_ appearance: Appearance) -> some View {
        switch appearance {
        case .light: MiniHome(palette: .light)
        case .dark: MiniHome(palette: .dark)
        case .system:
            // Light, with the dark one's right half on top.
            MiniHome(palette: .light).overlay {
                MiniHome(palette: .dark).mask {
                    HStack(spacing: 0) { Color.clear; Color.black }
                }
            }
        }
    }
}

/// The home screen at thumbnail size: a big reading over a device card.
private struct MiniHome: View {
    let palette: OhmPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("92").font(.system(size: 26, weight: .semibold)).tracking(-1).foregroundStyle(palette.text)
                Text("W").font(.system(size: 9, weight: .medium)).foregroundStyle(palette.accent)
            }
            HStack {
                RoundedRectangle(cornerRadius: 4).fill(palette.accentSoft).frame(width: 13, height: 13)
                Spacer()
                Capsule().fill(palette.accent).frame(width: 18, height: 11)
                    .overlay(alignment: .trailing) { Circle().fill(.white).padding(1.5) }
            }
            .padding(6)
            .background(palette.surface, in: .rect(cornerRadius: 9))
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background)
        .accessibilityHidden(true)
    }
}
