import Foundation

public enum HomeAssistantError: Error, Equatable, Sendable {
    /// The token is wrong or revoked, or its user isn't an administrator (HTTP 401 or 403).
    case unauthorized
    /// No answer: Tailscale off, the mini PC down, or a timeout.
    case unreachable(URLError.Code)
    /// Home Assistant no longer knows this plug.
    case plugNotFound
    /// Home Assistant answered, but the plug didn't, or it refused the command.
    case plug(String)
    /// Any other non-2xx status, with Home Assistant's message if it sent one.
    case http(status: Int, message: String?)
    case badResponse

    /// The problem is with one plug; Home Assistant itself works.
    public var isAboutThePlug: Bool {
        switch self {
        case .plugNotFound, .plug: true
        default: false
        }
    }
}

extension HomeAssistantError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unauthorized:
            "Home Assistant rejected the access token. Check that it's correct and belongs to an administrator."
        case .unreachable(.timedOut):
            "Home Assistant didn't answer in time. Is Tailscale connected?"
        case .unreachable:
            "Can't reach Home Assistant. Check that Tailscale is connected and the mini PC is running."
        case .plugNotFound:
            "Home Assistant doesn't know this plug anymore. Remove it from Ohm and add it again."
        case .plug(let message):
            "The plug didn't do that: \(message)"
        case .http(let status, let message):
            "Home Assistant answered with an error: \(message ?? "HTTP \(status)")"
        case .badResponse:
            "Home Assistant sent an unexpected answer."
        }
    }
}
