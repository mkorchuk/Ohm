import OhmKit
import SwiftUI

// Every warning in the app is one of these: a `ProblemNotice` for something that went wrong,
// a `CautionNote` for what a choice will do, or `cutPowerDialog` before a running PC loses power.

/// What went wrong in one sentence. The technical cause only shows after tapping Details.
struct ProblemNotice: View {
    @Environment(\.palette) private var palette
    let problem: Problem
    var symbol = "exclamationmark.triangle.fill"
    /// Leave it out where nothing can be tried again from here.
    var retry: (() -> Void)?

    @State private var showsDetail = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.warning)
                .frame(width: 32, height: 32)
                .background(palette.warningSoft, in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(problem.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 32)
                if showsDetail, let detail = problem.detail {
                    Text(detail)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
                if retry != nil || problem.detail != nil {
                    HStack {
                        if let retry {
                            Button("Try Again", action: retry).foregroundStyle(palette.accent)
                            Spacer()
                        }
                        if problem.detail != nil {
                            Button(showsDetail ? "Hide Details" : "Details") {
                                withAnimation(.snappy) { showsDetail.toggle() }
                            }
                            .foregroundStyle(palette.secondary)
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    // In a `Form` row, borderless buttons each take only their own taps.
                    .buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// `ProblemNotice` on its own card, for screens made of cards.
struct ProblemCard: View {
    let problem: Problem
    var retry: (() -> Void)?

    var body: some View {
        Card(radius: 24, padding: 16) { ProblemNotice(problem: problem, retry: retry) }
    }
}

/// One line about what a choice will do.
struct CautionNote: View {
    @Environment(\.palette) private var palette
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.warning)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The words for switching off a plug whose PC is on, the same on every screen.
enum CutPowerWarning {
    static let title = "Your PC is still on"

    static func message(canShutDown: Bool) -> String {
        canShutDown
            ? "Shut it down first, or you could lose unsaved work."
            : "Shut it down yourself first, or you could lose unsaved work."
    }
}

extension View {
    /// Asks before cutting the power of a running PC, and offers the safe shutdown where it's set up.
    func cutPowerDialog(for device: Binding<SmartDevice?>, onCut: @escaping (SmartDevice) -> Void) -> some View {
        modifier(CutPowerDialog(device: device, onCut: onCut))
    }
}

private struct CutPowerDialog: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var device: SmartDevice?
    let onCut: (SmartDevice) -> Void

    func body(content: Content) -> some View {
        // An alert, because iOS leaves "Cancel" out of a confirmation dialog.
        content.alert(
            CutPowerWarning.title,
            isPresented: Binding(get: { device != nil }, set: { if !$0 { device = nil } }),
            presenting: device
        ) { device in
            if app.canShutDownSafely(device) {
                Button("Shut Down PC") { app.turnPCOff(device) }
            }
            Button("Cut Power Anyway", role: .destructive) { onCut(device) }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            Text(CutPowerWarning.message(canShutDown: app.canShutDownSafely(device)))
        }
    }
}
