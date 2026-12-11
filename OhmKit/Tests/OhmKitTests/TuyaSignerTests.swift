import Foundation
import Testing
@testable import OhmKit

/// Vectors from Tuya's signing docs: https://developer.tuya.com/en/docs/iot/new-singnature
@Suite struct TuyaSignerTests {
    let signer = TuyaSigner(clientID: "1KAD46OrT9HafiKdsXeg", secret: "4OHBOnWOqaEC1mWXOpVL3yV50s0qGSRC")
    let t = "1588925778000"
    let nonce = "5138cc3a9033d69856923fd07b491173"
    let headers: [(name: String, value: String)] = [
        ("area_id", "29a33e8796834b1efa6"),
        ("call_id", "8afdb70ab2ed11eb85290242ac130003"),
    ]

    @Test func tokenRequestMatchesTuyaExample() {
        let sts = TuyaSigner.stringToSign(method: "GET", body: nil, signatureHeaders: headers, url: "/v1.0/token?grant_type=1")
        let sign = signer.sign(accessToken: nil, timestamp: t, nonce: nonce, stringToSign: sts)
        #expect(sign == "9E48A3E93B302EEECC803C7241985D0A34EB944F40FB573C7B5C2A82158AF13E")
    }

    @Test func businessRequestMatchesTuyaExample() {
        let url = TuyaSigner.canonicalURL(
            path: "/v2.0/apps/schema/users",
            query: [URLQueryItem(name: "page_size", value: "50"), URLQueryItem(name: "page_no", value: "1")]
        )
        #expect(url == "/v2.0/apps/schema/users?page_no=1&page_size=50")
        let sts = TuyaSigner.stringToSign(method: "GET", body: nil, signatureHeaders: headers, url: url)
        let sign = signer.sign(accessToken: "3f4eda2bdec17232f67c0b188af3eec1", timestamp: t, nonce: nonce, stringToSign: sts)
        #expect(sign == "AE4481C692AA80B25F3A7E12C3A5FD9BBF6251539DD78E565A1A72A508A88784")
    }

    @Test func stringToSignWithoutSignatureHeadersHasBlankLine() {
        let sts = TuyaSigner.stringToSign(method: "get", body: nil, url: "/v1.0/token?grant_type=1")
        #expect(sts == "GET\n\(TuyaSigner.emptyBodySHA256)\n\n/v1.0/token?grant_type=1")
    }

    @Test func contentHashOfBody() {
        #expect(TuyaSigner.contentSHA256(nil) == TuyaSigner.emptyBodySHA256)
        #expect(TuyaSigner.contentSHA256(Data()) == TuyaSigner.emptyBodySHA256)
        let body = Data(#"{"commands":[{"code":"switch_1","value":false}]}"#.utf8)
        #expect(TuyaSigner.contentSHA256(body) == "00b50034bf6f9712b4542677bacb54897c35a5ffb50acfd78e2a41a2b6f5915e")
    }

    @Test func canonicalURLWithoutQueryHasNoQuestionMark() {
        #expect(TuyaSigner.canonicalURL(path: "/v1.0/devices/x/status") == "/v1.0/devices/x/status")
    }
}
