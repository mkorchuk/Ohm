import Foundation
import Testing
@testable import OhmKit

/// Expected signatures were computed independently with Python's hmac/hashlib
/// for client "testClient", secret "testSecret", t 1700000000000, nonce "abc123".
@Suite struct TuyaClientTests {
    let statusPath = "/v1.0/devices/\(Fixtures.deviceID)/status"
    let commandsPath = "/v1.0/devices/\(Fixtures.deviceID)/commands"

    @Test func fetchesTokenThenSignedStatus() async throws {
        let transport = MockTransport(json: ["/v1.0/token": [Fixtures.token()], statusPath: [Fixtures.status]])
        let client = Fixtures.makeClient(transport)

        let points = try await client.deviceStatus(Fixtures.deviceID)
        #expect(points.count == 11)

        let requests = await transport.requests
        #expect(requests.count == 2)

        let tokenRequest = requests[0]
        #expect(tokenRequest.url?.absoluteString == "https://openapi.tuyaeu.com/v1.0/token?grant_type=1")
        #expect(tokenRequest.value(forHTTPHeaderField: "access_token") == nil)
        #expect(tokenRequest.value(forHTTPHeaderField: "sign") == "CE11B9FAE68432A961A2FA700F0BB971CC466A8AD3F845E52611052F0A50361E")

        let statusRequest = requests[1]
        #expect(statusRequest.httpMethod == "GET")
        #expect(statusRequest.value(forHTTPHeaderField: "client_id") == "testClient")
        #expect(statusRequest.value(forHTTPHeaderField: "access_token") == "tok123")
        #expect(statusRequest.value(forHTTPHeaderField: "t") == "1700000000000")
        #expect(statusRequest.value(forHTTPHeaderField: "nonce") == "abc123")
        #expect(statusRequest.value(forHTTPHeaderField: "sign_method") == "HMAC-SHA256")
        #expect(statusRequest.value(forHTTPHeaderField: "sign") == "ED8242E122020CA09F6EF378A278F32287DA34D4F2D4F892CB5E614DD6233368")
    }

    @Test func reusesTokenUntilItNearlyExpires() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            "/v1.0/token/ref123": [Fixtures.token("tok456", refresh: "ref456")],
            statusPath: [Fixtures.status],
        ])
        let clock = TestClock(Fixtures.start)
        let client = Fixtures.makeClient(transport, clock: clock)

        _ = try await client.deviceStatus(Fixtures.deviceID)
        _ = try await client.deviceStatus(Fixtures.deviceID)
        #expect(await transport.paths() == ["/v1.0/token", statusPath, statusPath])

        clock.advance(by: 7200 - 30) // inside the 60 s refresh margin
        _ = try await client.deviceStatus(Fixtures.deviceID)
        let requests = await transport.requests
        #expect(requests.map { $0.url!.path }.suffix(2) == ["/v1.0/token/ref123", statusPath])
        #expect(requests.last?.value(forHTTPHeaderField: "access_token") == "tok456")
    }

    @Test func fallsBackToNewTokenWhenRefreshFails() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token(), Fixtures.token("tok789")],
            "/v1.0/token/ref123": [#"{"success":false,"code":1012,"msg":"refresh token invalid"}"#],
            statusPath: [Fixtures.status],
        ])
        let clock = TestClock(Fixtures.start)
        let client = Fixtures.makeClient(transport, clock: clock)

        _ = try await client.deviceStatus(Fixtures.deviceID)
        clock.advance(by: 8000)
        _ = try await client.deviceStatus(Fixtures.deviceID)
        let requests = await transport.requests
        #expect(requests.map { $0.url!.path }.suffix(3) == ["/v1.0/token/ref123", "/v1.0/token", statusPath])
        #expect(requests.last?.value(forHTTPHeaderField: "access_token") == "tok789")
    }

    @Test func retriesOnceAfterTokenInvalidError() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token(), Fixtures.token("tok999")],
            statusPath: [#"{"success":false,"code":1010,"msg":"token invalid"}"#, Fixtures.status],
        ])
        let client = Fixtures.makeClient(transport)

        let points = try await client.deviceStatus(Fixtures.deviceID)
        #expect(points.isEmpty == false)
        let requests = await transport.requests
        #expect(requests.map { $0.url!.path } == ["/v1.0/token", statusPath, "/v1.0/token", statusPath])
        #expect(requests.last?.value(forHTTPHeaderField: "access_token") == "tok999")
    }

    @Test func doesNotRetryForeverOnTokenErrors() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            statusPath: [#"{"success":false,"code":1010,"msg":"token invalid"}"#],
        ])
        let client = Fixtures.makeClient(transport)
        await #expect(throws: TuyaError.api(code: 1010, message: "token invalid")) {
            try await client.deviceStatus(Fixtures.deviceID)
        }
        #expect(await transport.requests.count == 4)
    }

    @Test func surfacesAPIErrors() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            statusPath: [#"{"success":false,"code":1106,"msg":"permission deny"}"#],
        ])
        let client = Fixtures.makeClient(transport)
        await #expect(throws: TuyaError.api(code: 1106, message: "permission deny")) {
            try await client.deviceStatus(Fixtures.deviceID)
        }
    }

    @Test func surfacesHTTPErrors() async throws {
        let transport = MockTransport([
            "/v1.0/token": [.init(json: Fixtures.token())],
            statusPath: [.init(status: 503, json: "")],
        ])
        let client = Fixtures.makeClient(transport)
        await #expect(throws: TuyaError.http(status: 503)) {
            try await client.deviceStatus(Fixtures.deviceID)
        }
    }

    @Test func switchCommandIsSignedWithBodyHash() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            commandsPath: [#"{"success":true,"t":1,"result":true}"#],
        ])
        let client = Fixtures.makeClient(transport)

        try await client.setSwitch(false, deviceID: Fixtures.deviceID)

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(String(data: request.httpBody ?? Data(), encoding: .utf8) == #"{"commands":[{"code":"switch_1","value":false}]}"#)
        #expect(request.value(forHTTPHeaderField: "sign") == "E33DE544BFF753CC86F245BE241E7C0F77D34E73821032D1321F98E083FE2DFA")
    }

    @Test func rejectedCommandThrows() async throws {
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            commandsPath: [#"{"success":true,"t":1,"result":false}"#],
        ])
        let client = Fixtures.makeClient(transport)
        await #expect(throws: TuyaError.commandRejected) {
            try await client.setSwitch(true, deviceID: Fixtures.deviceID)
        }
    }

    @Test func linkedDevicesFollowsPages() async throws {
        let path = "/v1.0/iot-01/associated-users/devices"
        let transport = MockTransport(json: [
            "/v1.0/token": [Fixtures.token()],
            path: [
                #"{"success":true,"result":{"devices":[{"id":"a","name":"PC plug","online":true,"category":"cz"}],"has_more":true,"last_row_key":"k1"}}"#,
                #"{"success":true,"result":{"devices":[{"id":"b","name":"Lamp","online":false}],"has_more":false}}"#,
            ],
        ])
        let client = Fixtures.makeClient(transport)

        let devices = try await client.linkedDevices()
        #expect(devices.map(\.name) == ["PC plug", "Lamp"])
        #expect(devices.first?.category == "cz")
        let second = try #require(await transport.requests.last?.url)
        #expect(second.query?.contains("last_row_key=k1") == true)
    }
}
