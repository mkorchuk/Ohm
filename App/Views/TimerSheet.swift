import OhmKit
import SwiftUI

/// The plug's own countdown: when it reaches zero the plug flips its switch.
struct TimerSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let model: PlugModel

    @State private var minutes = 60
    @State private var confirmingCut = false

    private static let presets = [15, 30, 60, 120, 240]
    /// What a new countdown would do: the plug flips its switch. Nil without a fresh reading.
    private var turnsOn: Bool? { model.reading?.isOn.map { !$0 } }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                // Shown until the plug itself says it's over, so 0:00 can stay for a moment.
                if let countdown = model.countdown {
                    running(countdown)
                } else {
                    picker
                }
                if let error = model.lastError {
                    Label(error, systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(.red)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Timer")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .confirmationDialog("The PC is still running", isPresented: $confirmingCut, titleVisibility: .visible) {
                Button("Start Timer Anyway", role: .destructive) { start(turningOn: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("When the timer ends the plug switches off and cuts power to the PC. Shut Windows down before then.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func running(_ countdown: PlugModel.Countdown) -> some View {
        let now = Date()
        return VStack(alignment: .leading, spacing: 8) {
            Text(countdown.turnsOn ? "Turns on in" : "Turns off in")
                .font(.system(size: 16))
                .foregroundStyle(palette.secondary)
            Text(timerInterval: now...max(now, countdown.ends), countsDown: true)
                .font(.system(size: 72, weight: .semibold))
                .tracking(-3)
                .monospacedDigit()
                .foregroundStyle(palette.text)
            Text("at \(countdown.ends.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 16))
                .foregroundStyle(palette.secondary)
            Button {
                Task { await model.cancelCountdown() }
            } label: {
                Text("Cancel Timer")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(palette.muted, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(model.isSending)
            .padding(.top, 16)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(turnsOn.map { $0 ? "Turn on after" : "Turn off after" } ?? "Switch after")
                    .font(.system(size: 16))
                    .foregroundStyle(palette.secondary)
                Text(Self.label(minutes))
                    .font(.system(size: 56, weight: .semibold))
                    .tracking(-2)
                    .contentTransition(.numericText(value: Double(minutes)))
                    .animation(.snappy, value: minutes)
                    .foregroundStyle(palette.text)
            }

            HStack(spacing: 8) {
                ForEach(Self.presets, id: \.self) { preset in
                    Button { minutes = preset } label: {
                        Text(Self.label(preset))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(minutes == preset ? palette.onAccent : palette.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(minutes == preset ? palette.accent : palette.surface, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }

            Stepper("Adjust by 5 minutes", value: $minutes, in: 5...1440, step: 5)
                .foregroundStyle(palette.text)

            if turnsOn == false && model.device.powersPC {
                Label("Turning the plug off cuts power to the PC.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            Button {
                guard let turnsOn else { return }
                if model.wouldCutRunningPC { confirmingCut = true } else { start(turningOn: turnsOn) }
            } label: {
                Text("Start Timer")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(palette.accent, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(model.isSending || turnsOn == nil)
        }
        .sensoryFeedback(.selection, trigger: minutes)
    }

    private func start(turningOn: Bool) {
        Task { await model.startCountdown(seconds: minutes * 60, turningOn: turningOn) }
    }

    static func label(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
