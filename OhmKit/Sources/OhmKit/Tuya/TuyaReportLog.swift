import Foundation

/// One data-point report from `GET /v2.0/cloud/thing/{device_id}/report-logs`.
/// The plug reports `cur_power` when it changes (every ~35 s under load) and
/// `add_ele` every ~30 min with the energy used since its previous report.
public struct TuyaReportLog: Sendable, Equatable, Hashable, Codable {
    public var code: String
    /// Milliseconds since 1970.
    public var eventTime: Int64
    /// Tuya sends values as strings (`"955"`); kept as a `TuyaValue` in case a device doesn't.
    public var value: TuyaValue

    public init(code: String, eventTime: Int64, value: TuyaValue) {
        self.code = code
        self.eventTime = eventTime
        self.value = value
    }

    public var date: Date { Date(timeIntervalSince1970: Double(eventTime) / 1000) }
}

struct TuyaReportLogPage: Decodable {
    var logs: [TuyaReportLog]?
    var hasMore: Bool?
    var lastRowKey: String?
}
