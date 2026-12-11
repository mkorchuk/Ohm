import CryptoKit
import Foundation

/// Builds Tuya cloud API request signatures (HMAC-SHA256, "new" signing scheme).
///
/// Algorithm (https://developer.tuya.com/en/docs/iot/new-singnature):
/// ```
/// stringToSign = METHOD \n Content-SHA256 \n SignatureHeaders \n URL
/// token API:     str = client_id + t + nonce + stringToSign
/// business API:  str = client_id + access_token + t + nonce + stringToSign
/// sign = uppercase(hex(HMAC-SHA256(str, secret)))
/// ```
public struct TuyaSigner: Sendable {
    public let clientID: String
    private let secret: SymmetricKey

    public init(clientID: String, secret: String) {
        self.clientID = clientID
        self.secret = SymmetricKey(data: Data(secret.utf8))
    }

    /// SHA-256 of an empty body, as Tuya expects for GET requests.
    public static let emptyBodySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// Lowercase hex SHA-256 of the request body.
    public static func contentSHA256(_ body: Data?) -> String {
        guard let body, !body.isEmpty else { return emptyBodySHA256 }
        return SHA256.hash(data: body).hexString(uppercase: false)
    }

    /// Path plus query parameters sorted by key, e.g. `/v1.0/token?grant_type=1`.
    public static func canonicalURL(path: String, query: [URLQueryItem] = []) -> String {
        guard !query.isEmpty else { return path }
        let pairs = query
            .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            .map { "\($0.name)=\($0.value ?? "")" }
        return path + "?" + pairs.joined(separator: "&")
    }

    public static func stringToSign(
        method: String,
        body: Data?,
        signatureHeaders: [(name: String, value: String)] = [],
        url: String
    ) -> String {
        let headers = signatureHeaders.map { "\($0.name):\($0.value)\n" }.joined()
        return method.uppercased() + "\n" + contentSHA256(body) + "\n" + headers + "\n" + url
    }

    /// Final `sign` header value. Pass `accessToken: nil` for the token endpoints.
    public func sign(accessToken: String?, timestamp: String, nonce: String, stringToSign: String) -> String {
        let message = clientID + (accessToken ?? "") + timestamp + nonce + stringToSign
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: secret)
        return Data(mac).hexString(uppercase: true)
    }
}

extension Sequence where Element == UInt8 {
    func hexString(uppercase: Bool) -> String {
        let format = uppercase ? "%02X" : "%02x"
        return map { String(format: format, $0) }.joined()
    }
}
