import Foundation
import Synchronization
@testable import OhmKit

/// Fake HTTP transport: answers by URL path from queued JSON bodies (the last body repeats).
actor MockTransport: HTTPTransport {
    struct Reply: Sendable {
        var status: Int = 200
        var json: String
    }

    private var routes: [String: [Reply]]
    private(set) var requests: [URLRequest] = []

    init(_ routes: [String: [Reply]]) {
        self.routes = routes
    }

    init(json routes: [String: [String]]) {
        self.routes = routes.mapValues { $0.map { Reply(json: $0) } }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let path = request.url!.path
        guard var queue = routes[path], let reply = queue.first else {
            throw URLError(.unsupportedURL, userInfo: [NSURLErrorFailingURLStringErrorKey: path])
        }
        if queue.count > 1 { queue.removeFirst() }
        routes[path] = queue
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        return (Data(reply.json.utf8), response)
    }

    func paths() -> [String] { requests.map { $0.url!.path } }
}

/// Clock the test can move forward.
final class TestClock: Sendable {
    private let date: Mutex<Date>
    init(_ start: Date) { date = Mutex(start) }
    func now() -> Date { date.withLock { $0 } }
    func advance(by seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

enum Fixtures {
    static let deviceID = "ohmtestdevice000000000"
    static let credentials = TuyaCredentials(
        accessID: "testClient",
        accessSecret: "testSecret",
        baseURL: URL(string: "https://openapi.tuyaeu.com")!
    )
    /// 2023-11-14T22:13:20Z → t = 1700000000000
    static let start = Date(timeIntervalSince1970: 1_700_000_000)

    static func token(_ access: String = "tok123", refresh: String = "ref123", expire: Int = 7200) -> String {
        #"{"success":true,"t":1,"result":{"access_token":"\#(access)","expire_time":\#(expire),"refresh_token":"\#(refresh)","uid":"u1"}}"#
    }

    /// Real status payload from the PC plug (2026-12-11).
    static let status = """
    {"result":[{"code":"switch_1","value":true},{"code":"countdown_1","value":0},{"code":"add_ele","value":53},
    {"code":"cur_current","value":524},{"code":"cur_power","value":1065},{"code":"cur_voltage","value":2352},
    {"code":"test_bit","value":1},{"code":"fault","value":0},{"code":"relay_status","value":"2"},
    {"code":"random_time","value":""},{"code":"cycle_time","value":""}],
    "success":true,"t":1797026560358,"tid":"954c42f8f5ae11f18a22ce3b54eff6e3"}
    """

    /// Typical spec for a Tuya metering socket (category `cz`).
    static let specification = #"""
    {"success":true,"t":1,"result":{"category":"cz",
    "functions":[{"code":"switch_1","type":"Boolean","values":"{}"},
                 {"code":"countdown_1","type":"Integer","values":"{\"unit\":\"s\",\"min\":0,\"max\":86400,\"scale\":0,\"step\":1}"}],
    "status":[{"code":"switch_1","type":"Boolean","values":"{}"},
              {"code":"cur_power","type":"Integer","values":"{\"unit\":\"W\",\"min\":0,\"max\":99999,\"scale\":1,\"step\":1}"},
              {"code":"cur_voltage","type":"Integer","values":"{\"unit\":\"V\",\"min\":0,\"max\":5000,\"scale\":1,\"step\":1}"},
              {"code":"cur_current","type":"Integer","values":"{\"unit\":\"mA\",\"min\":0,\"max\":30000,\"scale\":0,\"step\":1}"},
              {"code":"add_ele","type":"Integer","values":"{\"unit\":\"kwh\",\"min\":0,\"max\":50000,\"scale\":3,\"step\":100}"}]}}
    """#

    static func makeClient(_ transport: MockTransport, clock: TestClock = TestClock(start)) -> TuyaClient {
        TuyaClient(credentials: credentials, transport: transport, now: { clock.now() }, nonce: { "abc123" })
    }

    static func decodeStatus() throws -> [TuyaDataPoint] {
        struct Envelope: Decodable { var result: [TuyaDataPoint] }
        return try JSONDecoder().decode(Envelope.self, from: Data(status.utf8)).result
    }

    static func decodeSpecification() throws -> TuyaSpecification {
        struct Envelope: Decodable { var result: TuyaSpecification }
        return try JSONDecoder().decode(Envelope.self, from: Data(specification.utf8)).result
    }
}
