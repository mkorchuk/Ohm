import Foundation

/// `GET /v1/status` from the Windows helper.
public struct PCHelperStatus: Decodable, Sendable, Equatable {
    public var hostname: String
    /// When Windows last started, if the helper's timestamp could be read.
    public var bootTime: Date?
    public var version: String
    /// A real shutdown has already been started.
    public var shutdownPending: Bool
    /// The helper only logs shutdown requests.
    public var dryRun: Bool

    public init(hostname: String, bootTime: Date? = nil, version: String, shutdownPending: Bool, dryRun: Bool) {
        self.hostname = hostname
        self.bootTime = bootTime
        self.version = version
        self.shutdownPending = shutdownPending
        self.dryRun = dryRun
    }

    enum CodingKeys: String, CodingKey { case hostname, bootTime, version, shutdownPending, dryRun }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostname = try c.decode(String.self, forKey: .hostname)
        version = try c.decode(String.self, forKey: .version)
        shutdownPending = try c.decode(Bool.self, forKey: .shutdownPending)
        dryRun = try c.decode(Bool.self, forKey: .dryRun)
        bootTime = (try? c.decodeIfPresent(String.self, forKey: .bootTime)).flatMap(Self.parseDate)
    }

    /// .NET writes up to 7 fractional digits (`2026-12-14T09:12:33.1234567+01:00`); drop them.
    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return try? Date(trimmed, strategy: .iso8601)
    }
}

/// `POST /v1/shutdown` answer.
public struct PCHelperShutdownResult: Decodable, Sendable, Equatable {
    public var accepted: Bool
    /// Dry run: the helper only logged the request; Windows keeps running.
    public var dryRun: Bool
    /// A shutdown was already under way.
    public var alreadyPending: Bool

    public init(accepted: Bool, dryRun: Bool, alreadyPending: Bool) {
        self.accepted = accepted
        self.dryRun = dryRun
        self.alreadyPending = alreadyPending
    }
}

public enum PCHelperError: Error, Equatable, Sendable {
    /// The token was missing or wrong (HTTP 401).
    case unauthorized
    /// No answer: Tailscale off, PC off, service stopped, or a timeout.
    case unreachable(URLError.Code)
    /// Any other non-2xx status, with the helper's `error` text if it sent one.
    case http(status: Int, message: String?)
    case badResponse
}

/// Talks to the Windows helper (see `WindowsHelper/` and `docs/setup/03-pc-helper-and-tailscale.md`).
public actor PCHelperClient {
    public let config: PCHelperConfig
    private let transport: HTTPTransport
    private let timeout: TimeInterval

    public init(config: PCHelperConfig, transport: HTTPTransport = URLSession.shared, timeout: TimeInterval = 8) {
        self.config = config
        self.transport = transport
        self.timeout = timeout
    }

    public func status() async throws -> PCHelperStatus {
        try await send("GET", "v1/status")
    }

    /// Asks Windows to shut down normally. Never forced: an app can still block it.
    public func shutdown() async throws -> PCHelperShutdownResult {
        try await send("POST", "v1/shutdown")
    }

    private struct ErrorBody: Decodable { var error: String }

    private func send<Result: Decodable>(_ method: String, _ path: String) async throws -> Result {
        var request = URLRequest(
            url: config.url.appending(path: path),
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError {
            throw PCHelperError.unreachable(error.code)
        }

        guard let http = response as? HTTPURLResponse else { throw PCHelperError.badResponse }
        switch http.statusCode {
        case 200..<300:
            do {
                return try JSONDecoder().decode(Result.self, from: data)
            } catch {
                throw PCHelperError.badResponse
            }
        case 401:
            throw PCHelperError.unauthorized
        default:
            let message = try? JSONDecoder().decode(ErrorBody.self, from: data).error
            throw PCHelperError.http(status: http.statusCode, message: message)
        }
    }
}
