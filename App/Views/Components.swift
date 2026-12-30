import OhmKit
import SwiftUI

/// Big number + unit, e.g. "99.0 W". Digits roll when the value changes.
struct BigReading: View {
    @Environment(\.palette) private var palette
    let value: Double?
    let unit: String
    var size: CGFloat = 112
    var digits = 1

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value.map { $0.formatted(.number.precision(.fractionLength(digits))) } ?? "–")
                .font(.system(size: size, weight: .semibold))
                .tracking(-size * 0.05)
                .monospacedDigit()
                .contentTransition(.numericText(value: value ?? 0))
                .animation(.snappy, value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(palette.text)
            Text(unit)
                .font(.system(size: size * 0.25, weight: .medium))
                .foregroundStyle(palette.accent)
        }
    }
}

/// Small on/off switch used on device cards.
struct PowerSwitch: View {
    @Environment(\.palette) private var palette
    let isOn: Bool?
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(isOn == true ? palette.accent : palette.muted)
                .frame(width: 56, height: 34)
                .overlay(alignment: isOn == true ? .trailing : .leading) {
                    Circle()
                        .fill(Color.white)
                        .padding(3)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                }
                .opacity(isBusy ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isOn == nil || isBusy)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: isOn)
        .sensoryFeedback(.impact(weight: .light), trigger: isOn)
        .accessibilityLabel("Power")
        .accessibilityValue(isOn == true ? "On" : "Off")
        .frame(minWidth: 56, minHeight: 44)
    }
}

/// Full-width slide-style power control at the bottom of a device screen.
struct PowerCapsule: View {
    @Environment(\.palette) private var palette
    let isOn: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? palette.accent : palette.muted)
                Text(isOn ? "Power on" : "Power off")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isOn ? palette.onAccent : palette.text)
                    .frame(maxWidth: .infinity)
                    .contentTransition(.opacity)
                Circle()
                    .fill(Color.white)
                    .frame(width: 60, height: 60)
                    .overlay {
                        if isBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(isOn ? palette.accent : palette.secondary)
                                .symbolEffect(.bounce, value: isOn)
                        }
                    }
                    .padding(8)
            }
            .frame(height: 76)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .animation(.spring(duration: 0.45, bounce: 0.25), value: isOn)
        .sensoryFeedback(.impact(weight: .medium), trigger: isOn)
        .accessibilityLabel(isOn ? "Turn off" : "Turn on")
    }
}

/// Rounded white (or dark) card.
struct Card<Content: View>: View {
    @Environment(\.palette) private var palette
    var radius: CGFloat = 28
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: .rect(cornerRadius: radius))
    }
}

struct StatTile: View {
    @Environment(\.palette) private var palette
    let value: Double?
    let digits: Int
    let label: String

    var body: some View {
        Card(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value.map { $0.formatted(.number.precision(.fractionLength(digits))) } ?? "–")
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value ?? 0))
                    .animation(.snappy, value: value)
                    .foregroundStyle(palette.text)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondary)
            }
        }
    }
}

struct StatusPill: View {
    @Environment(\.palette) private var palette
    let state: ComputerPowerState
    let isOnline: Bool
    /// Other plugs just say "On".
    let powersPC: Bool

    var body: some View {
        let (text, foreground, background): (String, Color, Color) =
            if !isOnline { ("Offline", palette.secondary, palette.muted) }
            else {
                switch state {
                case .running where !powersPC, .standby where !powersPC:
                    ("On", palette.success, palette.successSoft)
                case .running: ("PC running", palette.success, palette.successSoft)
                case .standby: ("Plug on · PC off", palette.text, palette.muted)
                case .unpowered: ("Off", palette.secondary, palette.muted)
                case .unknown: ("Connecting…", palette.secondary, palette.muted)
                }
            }
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(background, in: .capsule)
            .animation(.default, value: text)
    }
}

/// Circular toolbar-style icon button.
struct CircleIconButton: View {
    @Environment(\.palette) private var palette
    let title: String
    let systemImage: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(prominent ? palette.background : palette.text)
                .frame(width: 44, height: 44)
                .background(prominent ? palette.text : palette.surface, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

extension PlugReading {
    /// "Running · 92 W" for a PC's plug, "On · 92 W" for others.
    func summary(powersPC: Bool) -> String {
        let w = powerWatts.map { "\($0.formatted(.number.precision(.fractionLength(0)))) W" }
        let state = ComputerPowerState(reading: self)
        if !powersPC, state == .running || state == .standby {
            return ["On", w].compactMap { $0 }.joined(separator: " · ")
        }
        switch state {
        case .running: return ["Running", w].compactMap { $0 }.joined(separator: " · ")
        case .standby: return ["Plug on · PC off", w].compactMap { $0 }.joined(separator: " · ")
        case .unpowered: return "Off"
        case .unknown: return "Connecting…"
        }
    }
}

extension View {
    /// Mac sheets size themselves to their content, and a `List` or `ScrollView`
    /// has none, so give sheets a real size there. No effect on iOS.
    func macSheetSize(width: CGFloat = 460, height: CGFloat = 560) -> some View {
        #if os(macOS)
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        self
        #endif
    }
}
