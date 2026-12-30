import Foundation

/// How long to wait before polling again: failures (network down, plug offline, …)
/// double the wait, up to `maximum`.
public enum PollBackoff {
    public static let maximum: Duration = .seconds(60)

    /// - Parameters:
    ///   - base: the normal interval.
    ///   - failures: consecutive failed polls, counting the last one; 0 after a success.
    public static func delay(base: Duration, failures: Int) -> Duration {
        guard failures > 0 else { return base }
        return min(base * (1 << min(failures, 10)), max(base, maximum))
    }
}
