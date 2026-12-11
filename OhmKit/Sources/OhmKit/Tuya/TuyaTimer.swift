import Foundation

/// A cloud timer (schedule) stored on Tuya's side for one device:
/// `/v2.0/cloud/timer/device/{device_id}`. Tuya runs it, so it fires with the app closed.
///
/// Property names are the camel-case forms of Tuya's snake-case fields
/// (`timer_id`, `alias_name`, `timezone_id`), so the client's snake-case coders map them.
public struct TuyaTimer: Sendable, Equatable, Codable, Identifiable {
    /// Set by Tuya; nil for a timer that hasn't been added yet.
    public var timerId: String?
    public var aliasName: String
    /// `"HH:mm"`, 24-hour, in `timezoneId`.
    public var time: String
    /// IANA name, e.g. `"Europe/Kyiv"`.
    public var timezoneId: String
    /// `"yyyyMMdd"` for a one-off timer; `"00000000"` or nil when it repeats.
    public var date: String?
    /// Seven `0`/`1` digits, Sunday first. `"0000000"` = once.
    public var loops: String?
    public var functions: [TuyaCommand]
    public var enable: Bool?
    public var category: String?

    public var id: String { timerId ?? "new" }

    public init(
        timerId: String? = nil,
        aliasName: String,
        time: String,
        timezoneId: String,
        date: String? = nil,
        loops: String? = nil,
        functions: [TuyaCommand],
        enable: Bool? = nil,
        category: String? = nil
    ) {
        self.timerId = timerId
        self.aliasName = aliasName
        self.time = time
        self.timezoneId = timezoneId
        self.date = date
        self.loops = loops
        self.functions = functions
        self.enable = enable
        self.category = category
    }

    enum CodingKeys: String, CodingKey {
        case timerId, aliasName, time, timezoneId, date, loops, functions, enable, category
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Tuya documents the ID as a string but isn't consistent; accept a number too.
        if let id = try? c.decodeIfPresent(String.self, forKey: .timerId) {
            timerId = id
        } else if let id = try? c.decodeIfPresent(Int64.self, forKey: .timerId) {
            timerId = String(id)
        }
        aliasName = try c.decodeIfPresent(String.self, forKey: .aliasName) ?? ""
        time = try c.decode(String.self, forKey: .time)
        timezoneId = try c.decodeIfPresent(String.self, forKey: .timezoneId) ?? ""
        date = try c.decodeIfPresent(String.self, forKey: .date)
        loops = try c.decodeIfPresent(String.self, forKey: .loops)
        functions = try c.decodeIfPresent([TuyaCommand].self, forKey: .functions) ?? []
        enable = Self.decodeFlexibleBool(c, .enable)
        category = try c.decodeIfPresent(String.self, forKey: .category)
    }

    private static func decodeFlexibleBool(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Bool? {
        if let b = try? c.decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        return nil
    }
}
