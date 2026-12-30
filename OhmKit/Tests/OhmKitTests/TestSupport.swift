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
            throw URLError(.unsupportedURL, userInfo: [NSURLErrorFailingURLErrorKey: request.url!])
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
    /// Made up. Never use the real plug's address or Home Assistant's IDs for it.
    static let deviceID = "ohmtestdevice000000000"
    static let mac = "AABBCC001122"
    static let config = HomeAssistantConfig(address: "https://ha.example.ts.net", token: "testToken")!
    static let start = Date(timeIntervalSince1970: 1_700_000_000)

    static let commandPath = "/api/services/shelly/command"
    static let statisticsPath = "/api/services/recorder/get_statistics"

    static func client(_ transport: MockTransport) -> HomeAssistantClient {
        HomeAssistantClient(config: config, transport: transport)
    }

    static func plug(_ transport: MockTransport) -> ShellyPlug {
        ShellyPlug(client: client(transport), deviceID: deviceID)
    }

    /// Home Assistant's wrapper around a plug's (or an action's) answer.
    static func answer(_ json: String) -> String {
        #"{"changed_states":[],"service_response":\#(json)}"#
    }

    /// `Switch.GetStatus`, with the fields and layout of the real plug (firmware 2.2.2).
    static func status(on: Bool = true, watts: Double = 106.5, timer: (start: Int, duration: Int)? = nil) -> String {
        let timer = timer.map { #""timer_started_at":\#($0.start),"timer_duration":\#($0.duration),"timer_type":"toggle_after","# } ?? ""
        return answer("""
        {"id":0,"source":"WS_in","tag":null,"output":\(on),"apower":\(watts),\(timer)"voltage":235.2,"freq":50.1,"current":0.524,\
        "aenergy":{"total":1.644,"by_minute":[205.56,411.12,205.56],"minute_ts":1700000000},"temperature":{"tC":47.4,"tF":117.4}}
        """)
    }
}

extension URLRequest {
    /// The JSON body, for checking what was sent.
    var json: JSONValue? { httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
}
