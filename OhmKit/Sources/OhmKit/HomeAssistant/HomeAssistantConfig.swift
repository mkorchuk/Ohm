import Foundation

/// How to reach Home Assistant: its HTTPS address on the tailnet and a long-lived access token.
/// The token must belong to an administrator, because plug commands and statistics need one.
public struct HomeAssistantConfig: Codable, Sendable, Hashable {
    public private(set) var url: URL
    public private(set) var token: String

    /// From typed text. Accepts only a plain `https` address and a token without spaces.
    public init?(address: String, token: String) {
        guard let url = ServiceAddress.parse(address), let token = ServiceAddress.cleanToken(token) else { return nil }
        self.url = url
        self.token = token
    }

    public var host: String { url.host() ?? url.absoluteString }
}
