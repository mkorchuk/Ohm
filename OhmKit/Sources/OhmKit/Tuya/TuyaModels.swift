import Foundation

// MARK: - Credentials & regions

public struct TuyaCredentials: Sendable, Equatable, Codable {
    public var accessID: String
    public var accessSecret: String
    public var baseURL: URL

    public init(accessID: String, accessSecret: String, baseURL: URL) {
        self.accessID = accessID
        self.accessSecret = accessSecret
        self.baseURL = baseURL
    }

    public init(accessID: String, accessSecret: String, region: TuyaRegion) {
        self.init(accessID: accessID, accessSecret: accessSecret, baseURL: region.baseURL)
    }
}

/// Tuya data centers. Must match the region of the linked Smart Life account.
public enum TuyaRegion: String, CaseIterable, Sendable, Codable {
    case centralEurope, westernEurope, westernAmerica, easternAmerica, china, india, singapore

    public var baseURL: URL {
        let host = switch self {
        case .centralEurope: "openapi.tuyaeu.com"
        case .westernEurope: "openapi-weaz.tuyaeu.com"
        case .westernAmerica: "openapi.tuyaus.com"
        case .easternAmerica: "openapi-ueaz.tuyaus.com"
        case .china: "openapi.tuyacn.com"
        case .india: "openapi.tuyain.com"
        case .singapore: "openapi-sg.iotbing.com"
        }
        return URL(string: "https://\(host)")!
    }

    public var displayName: String {
        switch self {
        case .centralEurope: "Central Europe"
        case .westernEurope: "Western Europe"
        case .westernAmerica: "Western America"
        case .easternAmerica: "Eastern America"
        case .china: "China"
        case .india: "India"
        case .singapore: "Singapore"
        }
    }
}

// MARK: - Errors

public enum TuyaError: Error, Equatable, Sendable {
    /// Tuya answered with `success: false`.
    case api(code: Int, message: String)
    /// Non-2xx HTTP status.
    case http(status: Int)
    /// `success: true` but no `result` field.
    case missingResult
    /// The device refused a command (`result: false`).
    case commandRejected
    case invalidURL(String)

    /// "IoT Core trial quota is exhausted": the cloud plan's API calls are used up.
    /// Every device call fails until the quota resets or the plan is extended.
    public static let quotaExhaustedCode = 28841004

    public var isQuotaExhausted: Bool {
        if case .api(Self.quotaExhaustedCode, _) = self { return true }
        return false
    }
}

// MARK: - Polling

/// How long to wait before polling Tuya again. The cloud plan caps API calls, so polling
/// slows down after failures instead of hammering an API that's refusing us.
public enum PollBackoff {
    /// The longest wait after ordinary failures (network down, plug offline, …).
    public static let maximum: Duration = .seconds(300)
    /// The wait once the quota is used up: it won't come back within minutes.
    public static let quotaExhausted: Duration = .seconds(900)

    /// - Parameters:
    ///   - base: the normal interval.
    ///   - error: the last poll's error, or nil if it succeeded.
    ///   - failures: consecutive failed polls, counting this one.
    public static func delay(base: Duration, error: Error?, failures: Int) -> Duration {
        guard let error else { return base }
        if (error as? TuyaError)?.isQuotaExhausted == true { return max(base, quotaExhausted) }
        let doubled = base * (1 << min(max(failures, 1), 10))
        return min(doubled, max(base, maximum))
    }
}

// MARK: - JSON values

/// A Tuya data-point value: bool, integer, decimal, string (enums are strings) or null.
public enum TuyaValue: Sendable, Equatable, Hashable, Codable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    public var boolValue: Bool? { if case .bool(let v) = self { v } else { nil } }
    public var intValue: Int? {
        switch self {
        case .int(let v): v
        case .double(let v): Int(exactly: v)
        case .string(let v): Int(v)
        default: nil
        }
    }
    public var stringValue: String? { if case .string(let v) = self { v } else { nil } }
}

// MARK: - API payloads

public struct TuyaDataPoint: Sendable, Equatable, Codable {
    public var code: String
    public var value: TuyaValue

    public init(code: String, value: TuyaValue) {
        self.code = code
        self.value = value
    }
}

public typealias TuyaCommand = TuyaDataPoint

public struct TuyaDeviceInfo: Sendable, Equatable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var online: Bool?
    public var category: String?
    public var productName: String?
    public var icon: String?
}

/// `GET /v1.0/devices/{id}/specifications`: what the device can report and accept.
public struct TuyaSpecification: Sendable, Equatable, Decodable {
    public struct Item: Sendable, Equatable, Decodable {
        public var code: String
        public var type: String
        /// JSON string, e.g. `{"unit":"W","min":0,"max":99999,"scale":1,"step":1}`.
        public var values: String

        public var integerSpec: IntegerSpec? {
            guard type.lowercased() == "integer" else { return nil }
            return try? JSONDecoder().decode(IntegerSpec.self, from: Data(values.utf8))
        }
    }

    public struct IntegerSpec: Sendable, Equatable, Decodable {
        public var unit: String?
        public var min: Int?
        public var max: Int?
        public var scale: Int?
        public var step: Int?
    }

    public var category: String?
    public var functions: [Item]
    public var status: [Item]

    public func statusItem(_ code: String) -> Item? {
        status.first { $0.code == code } ?? functions.first { $0.code == code }
    }
}

struct TuyaEnvelope<Result: Decodable>: Decodable {
    var success: Bool
    var result: Result?
    var code: Int?
    var msg: String?
}

struct TuyaTokenResult: Decodable {
    var accessToken: String
    var expireTime: Int
    var refreshToken: String
    var uid: String?
}

struct TuyaLinkedDevicesPage: Decodable {
    var devices: [TuyaDeviceInfo]?
    var hasMore: Bool?
    var lastRowKey: String?
}
