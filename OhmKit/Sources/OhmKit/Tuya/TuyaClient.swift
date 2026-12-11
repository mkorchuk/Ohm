import Foundation

/// Talks to the Tuya cloud OpenAPI: signs requests, manages the access token,
/// and exposes the device calls Ohm needs.
public actor TuyaClient {
    public typealias Clock = @Sendable () -> Date
    public typealias NonceGenerator = @Sendable () -> String

    private let credentials: TuyaCredentials
    private let signer: TuyaSigner
    private let transport: HTTPTransport
    private let now: Clock
    private let makeNonce: NonceGenerator

    private var token: Token?
    private var tokenTask: Task<Token, Error>?

    /// Refresh the token this long before it actually expires.
    static let tokenRefreshMargin: TimeInterval = 60
    /// Tuya error codes meaning "token invalid/expired": refetch and retry once.
    static let tokenErrorCodes: Set<Int> = [1010, 1011]

    struct Token: Sendable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var uid: String?
    }

    public init(
        credentials: TuyaCredentials,
        transport: HTTPTransport = URLSession.shared,
        now: @escaping Clock = { Date() },
        nonce: @escaping NonceGenerator = { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }
    ) {
        self.credentials = credentials
        self.signer = TuyaSigner(clientID: credentials.accessID, secret: credentials.accessSecret)
        self.transport = transport
        self.now = now
        self.makeNonce = nonce
    }

    // MARK: - Devices

    /// Current data points, e.g. `switch_1`, `cur_power`.
    public func deviceStatus(_ deviceID: String) async throws -> [TuyaDataPoint] {
        try await perform("GET", "/v1.0/devices/\(deviceID)/status")
    }

    public func deviceInfo(_ deviceID: String) async throws -> TuyaDeviceInfo {
        try await perform("GET", "/v1.0/devices/\(deviceID)")
    }

    /// Codes, types, units and scales the device supports.
    public func specification(_ deviceID: String) async throws -> TuyaSpecification {
        try await perform("GET", "/v1.0/devices/\(deviceID)/specifications")
    }

    /// Devices in the Smart Life account linked to the cloud project.
    public func linkedDevices() async throws -> [TuyaDeviceInfo] {
        var devices: [TuyaDeviceInfo] = []
        var lastRowKey: String?
        repeat {
            var query = [URLQueryItem(name: "size", value: "20")]
            if let lastRowKey { query.append(URLQueryItem(name: "last_row_key", value: lastRowKey)) }
            let page: TuyaLinkedDevicesPage = try await perform(
                "GET", "/v1.0/iot-01/associated-users/devices", query: query
            )
            devices += page.devices ?? []
            lastRowKey = (page.hasMore == true) ? page.lastRowKey : nil
        } while lastRowKey != nil
        return devices
    }

    public func sendCommands(_ commands: [TuyaCommand], to deviceID: String) async throws {
        struct Body: Encodable { var commands: [TuyaCommand] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(Body(commands: commands))
        let accepted: Bool = try await perform("POST", "/v1.0/devices/\(deviceID)/commands", body: body)
        guard accepted else { throw TuyaError.commandRejected }
    }

    public func setSwitch(_ isOn: Bool, deviceID: String, code: String = "switch_1") async throws {
        try await sendCommands([TuyaCommand(code: code, value: .bool(isOn))], to: deviceID)
    }

    /// Starts the plug's own countdown: when it reaches 0 the plug flips its switch.
    /// 0 cancels a running countdown.
    public func setCountdown(_ seconds: Int, deviceID: String, code: String = "countdown_1") async throws {
        try await sendCommands([TuyaCommand(code: code, value: .int(seconds))], to: deviceID)
    }

    // MARK: - History

    /// Tuya's page-size limit for report logs.
    static let reportLogPageSize = 100

    /// Reports of one data point between two dates, oldest first. Pages through
    /// Tuya's results (100 per call); stops after `maxPages` to protect the API quota.
    public func reportLogs(
        deviceID: String,
        code: String,
        from start: Date,
        to end: Date,
        maxPages: Int = 30
    ) async throws -> [TuyaReportLog] {
        func millis(_ date: Date) -> String { String(Int64((date.timeIntervalSince1970 * 1000).rounded())) }
        var logs: [TuyaReportLog] = []
        var rowKey: String?
        for _ in 0..<maxPages {
            var query = [
                URLQueryItem(name: "codes", value: code),
                URLQueryItem(name: "start_time", value: millis(start)),
                URLQueryItem(name: "end_time", value: millis(end)),
                URLQueryItem(name: "size", value: String(Self.reportLogPageSize)),
            ]
            if let rowKey { query.append(URLQueryItem(name: "last_row_key", value: rowKey)) }
            let page: TuyaReportLogPage = try await perform(
                "GET", "/v2.0/cloud/thing/\(deviceID)/report-logs", query: query
            )
            logs += page.logs ?? []
            guard page.hasMore == true, let next = page.lastRowKey, !next.isEmpty else { break }
            rowKey = next
        }
        return logs.sorted { $0.eventTime < $1.eventTime }
    }

    // MARK: - Cloud timers (schedules)

    private static func timerPath(_ deviceID: String) -> String { "/v2.0/cloud/timer/device/\(deviceID)" }

    public func timers(deviceID: String) async throws -> [TuyaTimer] {
        try await perform("GET", Self.timerPath(deviceID))
    }

    /// Adds a timer and returns its new ID.
    @discardableResult
    public func addTimer(_ timer: TuyaTimer, deviceID: String) async throws -> String {
        struct Added: Decodable {
            var timerId: TuyaValue?
            var timeId: TuyaValue? // the docs' field table spells it this way
        }
        var body = timer
        body.timerId = nil
        body.enable = nil
        let added: Added = try await perform("POST", Self.timerPath(deviceID), body: try Self.snakeJSON(body))
        guard let id = added.timerId ?? added.timeId, let text = Self.idText(id) else { throw TuyaError.missingResult }
        return text
    }

    public func updateTimer(_ timer: TuyaTimer, deviceID: String) async throws {
        guard timer.timerId != nil else { throw TuyaError.missingResult }
        var body = timer
        body.enable = nil
        try await performAction("PUT", Self.timerPath(deviceID), body: try Self.snakeJSON(body))
    }

    public func setTimerEnabled(_ enabled: Bool, timerID: String, deviceID: String) async throws {
        struct Body: Encodable { var timerId: String; var enable: Bool }
        try await performAction(
            "PUT", Self.timerPath(deviceID) + "/state",
            body: try Self.snakeJSON(Body(timerId: timerID, enable: enabled))
        )
    }

    public func deleteTimers(_ timerIDs: [String], deviceID: String) async throws {
        guard !timerIDs.isEmpty else { return }
        struct Body: Encodable { var timerIds: String }
        let ids = timerIDs.joined(separator: ",")
        // Tuya wants the IDs in the query *and* the body.
        try await performAction(
            "DELETE", Self.timerPath(deviceID) + "/batch",
            query: [URLQueryItem(name: "timer_ids", value: ids)],
            body: try Self.snakeJSON(Body(timerIds: ids))
        )
    }

    private static func snakeJSON(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    private static func idText(_ value: TuyaValue) -> String? {
        switch value {
        case .string(let s): s
        case .int(let i): String(i)
        default: nil
        }
    }

    // MARK: - Token

    private func validAccessToken() async throws -> String {
        if let token, token.expiresAt > now().addingTimeInterval(Self.tokenRefreshMargin) {
            return token.accessToken
        }
        if let tokenTask {
            return try await tokenTask.value.accessToken
        }
        let previous = token
        let task = Task { try await self.obtainToken(refreshing: previous) }
        tokenTask = task
        defer { tokenTask = nil }
        let fresh = try await task.value
        token = fresh
        return fresh.accessToken
    }

    private func obtainToken(refreshing previous: Token?) async throws -> Token {
        if let previous, let refreshed = try? await fetchToken(path: "/v1.0/token/\(previous.refreshToken)") {
            return refreshed
        }
        return try await fetchToken(path: "/v1.0/token", query: [URLQueryItem(name: "grant_type", value: "1")])
    }

    private func fetchToken(path: String, query: [URLQueryItem] = []) async throws -> Token {
        let result: TuyaTokenResult = try await perform("GET", path, query: query, authenticated: false)
        return Token(
            accessToken: result.accessToken,
            refreshToken: result.refreshToken,
            expiresAt: now().addingTimeInterval(TimeInterval(result.expireTime)),
            uid: result.uid
        )
    }

    // MARK: - Requests

    private func perform<Result: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        authenticated: Bool = true
    ) async throws -> Result {
        let envelope: TuyaEnvelope<Result> = try await send(method, path, query: query, body: body, authenticated: authenticated)
        guard let result = envelope.result else { throw TuyaError.missingResult }
        return result
    }

    /// For calls whose `result` is just `true` (or absent): succeeds unless Tuya says
    /// `success: false` or `result: false`.
    private func performAction(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws {
        let envelope: TuyaEnvelope<LenientBool> = try await send(method, path, query: query, body: body)
        if envelope.result?.value == false { throw TuyaError.commandRejected }
    }

    /// Decodes any JSON; keeps it only if it's a Bool.
    private struct LenientBool: Decodable {
        var value: Bool?
        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Bool.self)
        }
    }

    private func send<Result: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        authenticated: Bool = true,
        retryOnTokenError: Bool = true
    ) async throws -> TuyaEnvelope<Result> {
        let accessToken = authenticated ? try await validAccessToken() : nil
        let request = try makeRequest(method, path, query: query, body: body, accessToken: accessToken)

        let (data, response) = try await transport.send(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TuyaError.http(status: http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(TuyaEnvelope<Result>.self, from: data)

        guard envelope.success else {
            let code = envelope.code ?? -1
            if authenticated, retryOnTokenError, Self.tokenErrorCodes.contains(code) {
                token = nil
                return try await send(method, path, query: query, body: body, retryOnTokenError: false)
            }
            throw TuyaError.api(code: code, message: envelope.msg ?? "Unknown Tuya error")
        }
        return envelope
    }

    private func makeRequest(
        _ method: String,
        _ path: String,
        query: [URLQueryItem],
        body: Data?,
        accessToken: String?
    ) throws -> URLRequest {
        let canonical = TuyaSigner.canonicalURL(path: path, query: query)
        let base = credentials.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + canonical) else { throw TuyaError.invalidURL(base + canonical) }

        let timestamp = String(Int64((now().timeIntervalSince1970 * 1000).rounded()))
        let nonce = makeNonce()
        let stringToSign = TuyaSigner.stringToSign(method: method, body: body, url: canonical)
        let sign = signer.sign(accessToken: accessToken, timestamp: timestamp, nonce: nonce, stringToSign: stringToSign)

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(credentials.accessID, forHTTPHeaderField: "client_id")
        request.setValue(sign, forHTTPHeaderField: "sign")
        request.setValue("HMAC-SHA256", forHTTPHeaderField: "sign_method")
        request.setValue(timestamp, forHTTPHeaderField: "t")
        request.setValue(nonce, forHTTPHeaderField: "nonce")
        request.setValue("en", forHTTPHeaderField: "lang")
        if let accessToken { request.setValue(accessToken, forHTTPHeaderField: "access_token") }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }
}
