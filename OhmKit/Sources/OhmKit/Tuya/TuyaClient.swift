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
        authenticated: Bool = true,
        retryOnTokenError: Bool = true
    ) async throws -> Result {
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
                return try await perform(method, path, query: query, body: body, retryOnTokenError: false)
            }
            throw TuyaError.api(code: code, message: envelope.msg ?? "Unknown Tuya error")
        }
        guard let result = envelope.result else { throw TuyaError.missingResult }
        return result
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
