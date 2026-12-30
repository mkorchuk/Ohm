import OhmKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// How often live readings ask Home Assistant, which passes each one on to the plug.
/// Only while someone can see the result.
enum LivePoll {
    /// A plug's own screen.
    static let plugScreen: Duration = .seconds(3)
    /// The home screen's device list. Paused while a plug screen is open on top of it.
    static let home: Duration = .seconds(10)
    /// Energy history, on any screen that shows it.
    static let usage: Duration = .seconds(60)
    /// The connection another device may save to iCloud Keychain, while this one waits for it.
    static let syncedConnection: Duration = .seconds(5)
    /// A window that's on screen while Ohm isn't the frontmost app (Mac).
    static let notFrontmost: Duration = .seconds(30)
}

/// Calls `poll` every `interval` until the task is cancelled. `poll` returns its error,
/// or nil on success; failures stretch the wait (see `PollBackoff`).
func pollLoop(every interval: Duration, waitFirst: Bool = false, _ poll: () async -> Error?) async {
    if waitFirst { try? await Task.sleep(for: interval) }
    var failures = 0
    while !Task.isCancelled {
        failures = await poll() == nil ? 0 : failures + 1
        try? await Task.sleep(for: PollBackoff.delay(base: interval, failures: failures))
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
                await pollLoop(every: frontmost ? interval : LivePoll.notFrontmost, waitFirst: !frontmost && hasPolled) {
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
