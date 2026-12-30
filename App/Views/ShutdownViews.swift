import OhmKit
import SwiftUI

// Shared pieces for the safe "Turn PC off" flow (plug screen, home screen, Mac menu bar).

extension SafeShutdown.Step {
    /// Short status for a subtitle line, e.g. "Waiting for the PC · 64 W".
    var shortText: String {
        switch self {
        case .checkingPlug, .checkingHelper: "Contacting the PC…"
        case .askingWindows: "Asking Windows to shut down…"
        case .waitingForPC(let watts):
            ["Shutting down", watts.map { "\($0.formatted(.number.precision(.fractionLength(0)))) W" }]
                .compactMap { $0 }.joined(separator: " · ")
        case .cuttingPower: "Switching the plug off…"
        case .finished(.poweredOff): "PC shut down · plug off"
        case .finished(.alreadyOff): "Plug off"
        case .finished(.failed(.cancelled)): "Stopped waiting · plug on"
        case .finished(.failed(.cutFailed)): "PC off · couldn't switch the plug off"
        case .finished(.failed): "Shutdown failed · plug on"
        }
    }

    /// Once the plug is being switched off, stopping can't take it back.
    var canStop: Bool { !isFinished && stage < 3 }

    /// 0…3 for the progress card's checklist.
    fileprivate var stage: Int {
        switch self {
        case .checkingPlug, .checkingHelper: 0
        case .askingWindows: 1
        case .waitingForPC: 2
        case .cuttingPower: 3
        case .finished: 4
        }
    }
}

/// Checklist card for a running or finished safe shutdown.
struct ShutdownProgressCard: View {
    @Environment(\.palette) private var palette
    let step: SafeShutdown.Step
    let onCancel: () -> Void
    let onDismiss: () -> Void

    private let stages = ["Reach the PC", "Ask Windows to shut down", "Wait for the PC to power down", "Switch the plug off"]

    var body: some View {
        Card(radius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Turn PC off")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Spacer()
                    if step.isFinished {
                        Button("Done", action: onDismiss)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                    } else if step.canStop {
                        Button("Stop", action: onCancel)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.secondary)
                            .buttonStyle(.plain)
                            .accessibilityHint("Stops waiting. The plug stays on.")
                    }
                }

                if case .finished(let result) = step {
                    outcome(result)
                } else {
                    ForEach(stages.indices, id: \.self) { index in
                        stageRow(index)
                    }
                }
            }
        }
        .animation(.snappy, value: step)
    }

    private func stageRow(_ index: Int) -> some View {
        HStack(spacing: 10) {
            Group {
                if index < step.stage {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.success)
                } else if index == step.stage {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(palette.secondary.opacity(0.5))
                }
            }
            .frame(width: 20)
            Text(stages[index])
                .foregroundStyle(index <= step.stage ? palette.text : palette.secondary)
            Spacer()
            if index == 2, case .waitingForPC(let watts?) = step {
                Text("\(watts.formatted(.number.precision(.fractionLength(0)))) W")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: watts))
                    .foregroundStyle(palette.accent)
            }
        }
        .font(.system(size: 15))
    }

    @ViewBuilder private func outcome(_ result: SafeShutdown.Result) -> some View {
        switch result {
        case .poweredOff:
            Label("Your PC is shut down and the plug is off.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(palette.success)
        case .alreadyOff:
            Label("The plug is already off.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(palette.success)
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 6) {
                ProblemNotice(problem: Problem(failure), symbol: failure == .cancelled ? "pause.fill" : "exclamationmark.triangle.fill")
                if failure.plugWasLeftOn {
                    Text("The plug was left on.")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondary)
                        .padding(.leading, 44) // Under the notice's text, past its icon.
                }
            }
        }
    }
}

extension SafeShutdown.Failure {
    /// True for every failure except a failed cut after the PC was already off.
    var plugWasLeftOn: Bool {
        if case .cutFailed = self { false } else { true }
    }
}
