import Foundation

/// How to reach the Windows helper on a PC: its HTTPS address on the tailnet
/// (from `tailscale serve`, e.g. `https://pc.tailnet.ts.net`) and its bearer token.
public struct PCHelperConfig: Codable, Sendable, Hashable {
    public private(set) var url: URL
    public private(set) var token: String

    /// Accepts only a plain `https` address (no path or query) and a token without spaces.
    public init?(url: URL, token: String) {
        guard let url = ServiceAddress.normalized(url), let token = ServiceAddress.cleanToken(token) else { return nil }
        self.url = url
        self.token = token
    }

    /// From typed text: trims whitespace and adds `https://` when the scheme is missing.
    public init?(address: String, token: String) {
        guard let url = ServiceAddress.parse(address) else { return nil }
        self.init(url: url, token: token)
    }

    /// From the tray app's QR code: `ohm://pair-helper?url=<https url>&token=<token>`.
    public init?(pairingURL: URL) {
        guard pairingURL.scheme?.lowercased() == Self.pairingScheme,
              pairingURL.host()?.lowercased() == Self.pairingHost,
              let items = URLComponents(url: pairingURL, resolvingAgainstBaseURL: false)?.queryItems,
              let address = items.first(where: { $0.name == "url" })?.value,
              let token = items.first(where: { $0.name == "token" })?.value,
              let url = URL(string: address)
        else { return nil }
        self.init(url: url, token: token)
    }

    public static let pairingScheme = "ohm"
    public static let pairingHost = "pair-helper"

    public var host: String { url.host() ?? url.absoluteString }
}
