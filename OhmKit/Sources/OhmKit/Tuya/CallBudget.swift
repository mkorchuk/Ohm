import Foundation

/// A monthly allowance of Tuya API calls, and how much of it this device has used.
///
/// Tuya's trial bills every call against a small monthly resource pack ($0.20, about
/// 54,000 calls at $3.71 per million). Once it's spent, every device call fails until it
/// refreshes. The budget paces automatic polling so the month's calls last the month:
/// `stretch` says how much to lengthen polling intervals.
///
/// Each device counts only its own calls, so `monthlyLimit` is this device's share.
public struct CallBudget: Codable, Equatable, Sendable {
    /// The whole resource pack: $0.20 at $3.71 per million calls.
    public static let packCalls = 54_000
    /// The default share for one device, leaving the rest for another (iPhone and Mac).
    public static let defaultLimit = packCalls / 2
    /// Calls kept back from automatic polling, for switching and screens opened by hand.
    /// It also bounds `stretch`: just above the reserve, polling is at most ~33× slower.
    public static let reserveFraction = 0.03

    /// Calls per period on this device.
    public var monthlyLimit: Int
    /// The day of the month the pack refreshes (1–28). Change it with `changeResetDay`.
    public private(set) var resetDay: Int
    /// The start of the period `used` counts.
    public private(set) var periodStart: Date?
    public private(set) var used: Int

    public init(monthlyLimit: Int = Self.defaultLimit, resetDay: Int = 1) {
        self.monthlyLimit = monthlyLimit
        self.resetDay = min(max(resetDay, 1), 28)
        self.used = 0
    }

    /// The month-long period containing `date`, starting at midnight on `resetDay`.
    public func period(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        if (parts.day ?? 1) < resetDay {
            parts.month = (parts.month ?? 1) - 1
        }
        parts.day = resetDay
        let start = calendar.date(from: parts).map { calendar.startOfDay(for: $0) } ?? date
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(30 * 86_400)
        return DateInterval(start: start, end: end)
    }

    /// Calls used in the period containing `date` (0 once a new period has begun).
    public func used(at date: Date, calendar: Calendar = .current) -> Int {
        periodStart == period(containing: date, calendar: calendar).start ? used : 0
    }

    /// Moves the reset day, keeping the calls counted so far in the current period.
    public mutating func changeResetDay(to day: Int, at date: Date, calendar: Calendar = .current) {
        let usedNow = used(at: date, calendar: calendar)
        resetDay = min(max(day, 1), 28)
        periodStart = period(containing: date, calendar: calendar).start
        used = usedNow
    }

    public mutating func record(_ calls: Int = 1, at date: Date, calendar: Calendar = .current) {
        let start = period(containing: date, calendar: calendar).start
        if periodStart != start {
            periodStart = start
            used = 0
        }
        used += calls
    }

    /// How much to lengthen automatic polling: 1 while usage is on pace, more once it runs
    /// ahead. Nil once only the reserve is left: stop polling.
    ///
    /// It compares the rate the remaining calls allow until the period ends with the even
    /// rate (the limit spread over the whole period).
    public func stretch(at date: Date, calendar: Calendar = .current) -> Double? {
        guard monthlyLimit > 0 else { return nil }
        let period = period(containing: date, calendar: calendar)
        let remaining = Double(monthlyLimit - used(at: date, calendar: calendar))
        let reserve = Double(monthlyLimit) * Self.reserveFraction
        guard remaining > reserve else { return nil }

        let evenRate = Double(monthlyLimit) / period.duration
        let allowedRate = remaining / max(period.end.timeIntervalSince(date), 60)
        guard allowedRate < evenRate else { return 1 }
        return evenRate / allowedRate
    }
}

/// Passes requests through to another transport and reports each one, so the app can
/// count every Tuya call (token requests included; they're billed too).
public struct CountingTransport: HTTPTransport {
    private let base: HTTPTransport
    private let onSend: @Sendable () -> Void

    public init(_ base: HTTPTransport, onSend: @escaping @Sendable () -> Void) {
        self.base = base
        self.onSend = onSend
    }

    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        onSend()
        return try await base.send(request)
    }
}
