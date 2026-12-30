import Foundation

/// Talks to Home Assistant's REST API (see `docs/setup/01-mini-pc-home-assistant.md`).
///
/// Everything about a plug goes through `shelly.command`, which asks the plug itself. That way a
/// reading is never a stored value, and an unreachable plug is an error instead of being ignored.
public actor HomeAssistantClient {
    public let config: HomeAssistantConfig
    private let transport: HTTPTransport
    private let timeout: TimeInterval

    public init(config: HomeAssistantConfig, transport: HTTPTransport = URLSession.shared, timeout: TimeInterval = 12) {
        self.config = config
        self.transport = transport
        self.timeout = timeout
    }

    // MARK: Server

    public func serverInfo() async throws -> HomeAssistantInfo {
        try await send("GET", "api/config")
    }

    // MARK: Plugs

    /// The Shelly plugs Home Assistant knows.
    public func plugs() async throws -> [DiscoveredPlug] {
        struct Body: Encodable { var template: String }
        let entities: [ShellyEntity] = try await send("POST", "api/template", body: Body(template: ShellyEntity.template))
        return DiscoveredPlug.plugs(from: entities)
    }

    /// Runs one of the plug's own methods, e.g. `Switch.GetStatus`, and returns its answer.
    /// - Parameter deviceID: Home Assistant's device ID (`SmartDevice.homeAssistantID`).
    public func command<Result: Decodable & Sendable>(
        _ method: String,
        params: [String: JSONValue]? = nil,
        deviceID: String,
        as type: Result.Type = Result.self
    ) async throws -> Result {
        do {
            let answer: ServiceResponse<Result> = try await send(
                "POST", "api/services/shelly/command",
                query: [URLQueryItem(name: "return_response", value: nil)],
                body: CommandBody(device_id: deviceID, command: method, params: params)
            )
            return answer.service_response
        } catch HomeAssistantError.http(let status, let message) {
            let message = message ?? "HTTP \(status)"
            if status == 400, message.contains(deviceID), message.localizedCaseInsensitiveContains("not found") {
                throw HomeAssistantError.plugNotFound
            }
            throw HomeAssistantError.plug(message)
        }
    }

    // MARK: Statistics

    public enum StatisticsPeriod: String, Sendable, Encodable { case fiveMinutes = "5minute", hour, day, month }
    public enum StatisticsType: String, Sendable, Encodable { case change, mean, min, max }

    /// Recorded statistics by sensor, oldest first, in kWh and W. Sensors without data are left out.
    public func statistics(
        for sensors: [String],
        period: StatisticsPeriod,
        types: Set<StatisticsType>,
        from start: Date,
        to end: Date? = nil
    ) async throws -> [String: [StatisticRow]] {
        struct Body: Encodable {
            var statistic_ids: [String]
            var period: StatisticsPeriod
            var types: [StatisticsType]
            var start_time: String
            var end_time: String?
            var units = ["energy": "kWh", "power": "W"]
        }
        struct Payload: Decodable, Sendable { var statistics: [String: [StatisticRow]] }
        let answer: ServiceResponse<Payload> = try await send(
            "POST", "api/services/recorder/get_statistics",
            query: [URLQueryItem(name: "return_response", value: nil)],
            body: Body(
                statistic_ids: sensors,
                period: period,
                types: types.sorted { $0.rawValue < $1.rawValue },
                start_time: start.formatted(.iso8601),
                end_time: end?.formatted(.iso8601)
            )
        )
        return answer.service_response.statistics
    }

    // MARK: Adding a device (config flow)

    /// Starts adding a device of an integration, e.g. `shelly`. This API isn't in Home
    /// Assistant's REST documentation, so it may change with an update.
    public func startSetup(of integration: String) async throws -> SetupStep {
        try await send("POST", "api/config/config_entries/flow", body: ["handler": integration], timeout: 60)
    }

    /// Answers the form of the step a setup is waiting on.
    public func continueSetup(_ flowID: String, with input: [String: JSONValue]) async throws -> SetupStep {
        try await send("POST", "api/config/config_entries/flow/\(flowID)", body: input, timeout: 60)
    }

    public func cancelSetup(_ flowID: String) async throws {
        _ = try await data("DELETE", "api/config/config_entries/flow/\(flowID)", query: [], body: nil, timeout: timeout)
    }

    // MARK: Requests

    private struct ServiceResponse<Result: Decodable & Sendable>: Decodable, Sendable { var service_response: Result }
    private struct CommandBody: Encodable {
        var device_id: String
        var command: String
        var params: [String: JSONValue]?
    }
    private struct ErrorBody: Decodable { var message: String }

    private func send<Result: Decodable>(_ method: String, _ path: String) async throws -> Result {
        try decode(try await data(method, path, query: [], body: nil, timeout: timeout))
    }

    private func send<Result: Decodable>(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: some Encodable, timeout: TimeInterval? = nil
    ) async throws -> Result {
        try decode(try await data(method, path, query: query, body: try JSONEncoder().encode(body), timeout: timeout ?? self.timeout))
    }

    private func decode<Result: Decodable>(_ data: Data) throws -> Result {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Result.self, from: data)
        } catch {
            throw HomeAssistantError.badResponse
        }
    }

    private func data(
        _ method: String, _ path: String, query: [URLQueryItem], body: Data?, timeout: TimeInterval
    ) async throws -> Data {
        var url = config.url.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw HomeAssistantError.unreachable(error.code)
        }

        guard let http = response as? HTTPURLResponse else { throw HomeAssistantError.badResponse }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw HomeAssistantError.unauthorized
        case 502, 503, 504: throw HomeAssistantError.unreachable(.cannotConnectToHost) // Tailscale is up, Home Assistant isn't.
        default:
            let message = try? JSONDecoder().decode(ErrorBody.self, from: data).message
            throw HomeAssistantError.http(status: http.statusCode, message: message)
        }
    }
}
