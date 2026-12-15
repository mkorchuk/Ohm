import OhmKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// How often live readings poll Tuya. The cloud plan caps API calls (a call every 3 s
/// used up the trial's quota), so poll gently and only while someone can see the result.
enum LivePoll {
    /// A plug's own screen.
    static let plugScreen: Duration = .seconds(10)
    /// The home screen's device list. Paused while a plug screen is open on top of it.
    static let home: Duration = .seconds(30)
    /// A window that's on screen while Ohm isn't the frontmost app (Mac).
    static let notFrontmost: Duration = .seconds(120)
    /// How often to look again once the call budget has stopped automatic polling.
    static let budgetRecheck: Duration = .seconds(900)
}

/// Calls `poll` every `interval` until the task is cancelled. `poll` returns its error,
/// or nil on success; failures stretch the wait (see `PollBackoff`).
///
/// `stretch` is the call budget's pacing (`AppModel.pollingStretch`): it multiplies the
/// wait, and nil skips polls (checking again every `budgetRecheck`). The first poll
/// always runs, so a screen someone just opened still shows fresh data.
func pollLoop(
    every interval: Duration,
    waitFirst: Bool = false,
    stretch: () -> Double? = { 1 },
    _ poll: () async -> Error?
) async {
    var mayPoll = true
    if waitFirst {
        try? await Task.sleep(for: interval)
        mayPoll = stretch() != nil
    }
    var failures = 0
    var delay = interval
    while !Task.isCancelled {
        if mayPoll {
            let error = await poll()
            failures = error == nil ? 0 : failures + 1
            delay = PollBackoff.delay(base: interval, error: error, failures: failures)
        }
        let factor = stretch()
        mayPoll = factor != nil
        try? await Task.sleep(for: factor.map { delay * $0 } ?? LivePoll.budgetRecheck)
    }
}

extension View {
    /// Polls while this view's scene is on screen: every `interval` while Ohm is in front,
    /// every `LivePoll.notFrontmost` while it isn't, and not at all in the background.
    /// `isPaused` stops it too (e.g. the home screen while a plug screen covers it).
    func livePolling(
        every interval: Duration,
        id: some Equatable,
        isPaused: Bool = false,
        _ poll: @escaping () async -> Error?
    ) -> some View {
        modifier(LivePolling(interval: interval, id: id, isPaused: isPaused, poll: poll))
    }
}

private struct LivePolling<ID: Equatable>: ViewModifier {
    let interval: Duration
    let id: ID
    let isPaused: Bool
    let poll: () async -> Error?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var app
    @State private var isFrontmost = LivePolling.appIsActive
    @State private var hasPolled = false

    private struct Key: Equatable {
        let id: ID
        let running: Bool
        let frontmost: Bool
    }

    func body(content: Content) -> some View {
        let running = !isPaused && scenePhase != .background
        let frontmost = isFrontmost && scenePhase == .active
        content
            .task(id: Key(id: id, running: running, frontmost: frontmost)) {
                guard running else { return }
                // Coming to the front refreshes at once; dropping back just slows down.
                await pollLoop(every: frontmost ? interval : LivePoll.notFrontmost, waitFirst: !frontmost && hasPolled, stretch: app.pollingStretch) {
                    hasPolled = true
                    return await poll()
                }
            }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                isFrontmost = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                isFrontmost = false
            }
            #endif
    }

    private static var appIsActive: Bool {
        #if os(macOS)
        NSApplication.shared.isActive
        #else
        true
        #endif
    }
}
