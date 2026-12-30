import Foundation
import Testing
@testable import OhmKit

/// Plays the plug's side of the Bluetooth protocol: answers in chunks, one frame at a time.
private actor FakeChannel: PlugChannel {
    /// Frames to send, with the length to announce (nil: the real one).
    private var answers: [(announced: Int?, frame: Data)]
    private let chunk: Int
    /// How often the length reads 0 before an answer is ready.
    private var notReady: Int
    private let endless: Bool
    private var sending = Data()
    private(set) var written: [(PlugCharacteristic, Data)] = []
    private(set) var disconnects = 0

    init(_ answers: [String], announced: Int? = nil, chunk: Int = 20, notReady: Int = 0, endless: Bool = false) {
        self.answers = answers.map { (announced, Data($0.utf8)) }
        self.chunk = chunk
        self.notReady = notReady
        self.endless = endless
    }

    func connect() async throws {}
    func write(_ data: Data, to characteristic: PlugCharacteristic) async throws { written.append((characteristic, data)) }
    func disconnect() async { disconnects += 1 }

    func read(_ characteristic: PlugCharacteristic) async throws -> Data {
        if characteristic == .rxControl {
            if notReady > 0 { notReady -= 1; return PlugFrame.header(0) }
            guard !answers.isEmpty else { return PlugFrame.header(0) }
            let next = answers.removeFirst()
            sending = next.frame
            return PlugFrame.header(next.announced ?? next.frame.count)
        }
        if endless { return Data(repeating: 0x20, count: 4096) }
        defer { sending = Data(sending.dropFirst(chunk)) }
        return Data(sending.prefix(chunk))
    }
}

@Suite struct PlugLinkTests {
    private func call(_ channel: FakeChannel, _ params: [String: JSONValue]? = nil, timeout: Duration = .seconds(5)) async throws -> JSONValue {
        try await PlugRPC(channel: channel, pollInterval: .milliseconds(1)).call("Test.Run", params: params, timeout: timeout)
    }

    @Test func sendsTheLengthThenTheRequest() async throws {
        let channel = FakeChannel([#"{"id":1,"result":{"ok":true}}"#])
        #expect(try await call(channel, ["a": 1]) == ["ok": true])
        let written = await channel.written
        #expect(written.map(\.0) == [.txControl, .data])
        #expect(try JSONDecoder().decode(JSONValue.self, from: written[1].1) == ["id": 1, "method": "Test.Run", "params": ["a": 1]])
        #expect(try PlugFrame.length(written[0].1) == written[1].1.count)
        #expect(await channel.disconnects == 0)
    }

    @Test func lengthIsBigEndian() throws {
        #expect(PlugFrame.header(0x0102) == Data([0, 0, 1, 2]))
        #expect(try PlugFrame.length(Data([0, 0, 1, 2])) == 0x0102)
        #expect(throws: PlugLinkError.badResponse) { try PlugFrame.length(Data([0, 1])) }
    }

    @Test(arguments: [1, 7, 500]) func joinsSplitReads(chunk: Int) async throws {
        let channel = FakeChannel([#"{"id":1,"src":"plug","result":{"text":"żółw, longer than one chunk"}}"#], chunk: chunk)
        #expect(try await call(channel) == ["text": "żółw, longer than one chunk"])
    }

    @Test func waitsWhileTheLengthIsZero() async throws {
        #expect(try await call(FakeChannel([#"{"id":1,"result":2}"#], notReady: 5)) == 2)
    }

    @Test func givesUpWhenNoAnswerComes() async {
        let channel = FakeChannel([])
        await #expect(throws: PlugLinkError.timedOut) { try await call(channel, timeout: .milliseconds(20)) }
        #expect(await channel.disconnects == 1)
    }

    /// `Shelly.SetAuth` answers with null.
    @Test(arguments: [#"{"id":1,"result":null}"#, #"{"id":1}"#]) func emptyResults(json: String) async throws {
        #expect(try await call(FakeChannel([json])) == .null)
    }

    /// Some firmware announces a wrong length.
    @Test func acceptsACompleteAnswerWithAnOversizedLength() async throws {
        #expect(try await call(FakeChannel([#"{"id":1,"result":3}"#], announced: 0xFFFF_FFFF)) == 3)
    }

    @Test func rejectsAnEndlessAnswer() async {
        let channel = FakeChannel(["x"], announced: 0xFFFF_FFFF, endless: true)
        await #expect(throws: PlugLinkError.badResponse) { try await call(channel) }
        #expect(await channel.disconnects == 1)
    }

    @Test(arguments: ["not json", "[1]", #"{"id":1,"result":"#]) func rejectsGarbage(json: String) async {
        await #expect(throws: PlugLinkError.badResponse) { try await call(FakeChannel([json])) }
    }

    @Test func skipsFramesOfOtherCalls() async throws {
        let channel = FakeChannel([#"{"method":"NotifyStatus","params":{}}"#, #"{"id":99,"result":1}"#, #"{"id":1,"result":5}"#])
        #expect(try await call(channel) == 5)
    }

    @Test func refusalKeepsTheConnection() async {
        let channel = FakeChannel([#"{"id":1,"error":{"code":-103,"message":"Bad argument"}}"#])
        await #expect(throws: PlugLinkError.refused(method: "Test.Run", code: -103, message: "Bad argument")) { try await call(channel) }
        #expect(await channel.disconnects == 0)
    }

    @Test func hangsUpWhenCancelled() async throws {
        let channel = FakeChannel([])
        let task = Task { try await call(channel, timeout: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await channel.disconnects == 1)
    }

    /// The plug may quote a value it didn't like.
    @Test func passwordsStayOutOfErrors() async {
        let answer = #"{"id":1,"error":{"code":-103,"message":"Argument 'pass', value 'hunter2hunter2' bad"}}"#
        let link = PlugRPC(channel: FakeChannel([answer]), pollInterval: .milliseconds(1))
        let wifi = WiFiCredentials(ssid: "Home", password: "hunter2hunter2")
        await #expect(throws: PlugLinkError.refused(method: "WiFi.SetConfig", code: -103, message: nil)) { try await link.joinWiFi(wifi) }
        #expect(!"\(wifi) \(String(reflecting: wifi))".contains("hunter2"))
    }
}

@Suite struct PlugAdvertisementTests {
    /// Company ID, flags, hardware address (reversed) and model ID of a Plug M Gen3.
    private func data(flags: UInt8 = 0x04, model: [UInt8] = [0x0B, 0x65, 0x18]) -> Data {
        Data([0xA9, 0x0B, 0x01, flags, 0x00, 0x0A, 0x22, 0x11, 0x00, 0xCC, 0xBB, 0xAA] + model)
    }

    @Test func readsANewPlug() {
        #expect(PlugAdvertisement(manufacturerData: data(), name: "ShellyPlugMG3-AABBCC001122")
            == PlugAdvertisement(mac: "aabbcc001122", model: "Shelly Plug M Gen3", readiness: .ready))
        #expect(PlugAdvertisement(manufacturerData: data(), name: nil)?.mac == "aabbcc001122")
    }

    @Test(arguments: [
        (UInt8(0x05), PlugAdvertisement.Readiness.ready), (0x20, .locked), (0x24, .locked), (0x06, .hasPassword), (0x01, .alreadySetUp),
    ])
    func readiness(flags: UInt8, expected: PlugAdvertisement.Readiness) {
        #expect(PlugAdvertisement(manufacturerData: data(flags: flags), name: nil)?.readiness == expected)
    }

    @Test func namesHelpWithoutAModel() {
        #expect(PlugAdvertisement(manufacturerData: Data([0xA9, 0x0B, 0x01, 0x04, 0x00]), name: "ShellyPlugXG5-AABBCC001122")?.mac == "aabbcc001122")
        #expect(PlugAdvertisement(manufacturerData: data(model: []), name: "AABBCC001122")?.model == nil)
        #expect(PlugAdvertisement(manufacturerData: data(model: []), name: "Shelly1MiniG3-AABBCC001122") == nil)
        #expect(PlugAdvertisement(manufacturerData: data(), name: "Anything")?.model == "Shelly Plug M Gen3")
    }

    @Test(arguments: [
        [], [0xA9], [0xA9, 0x0B], [0x4C, 0x00, 0x01, 0x04, 0x00], [0xA9, 0x0B, 0x01, 0x04], [0xA9, 0x0B, 0x01, 0x04, 0x00],
        [0xA9, 0x0B, 0xFF, 0x01, 0x04, 0x00], [0xA9, 0x0B, 0x01, 0x04, 0x00, 0x0A, 0x22, 0x11],
    ] as [[UInt8]])
    func garbage(bytes: [UInt8]) {
        #expect(PlugAdvertisement(manufacturerData: Data(bytes), name: nil) == nil)
    }

    @Test func survivesRandomBytes() {
        for _ in 0..<2000 {
            let bytes = (0..<Int.random(in: 0...24)).map { _ in UInt8.random(in: 0...255) }
            _ = PlugAdvertisement(manufacturerData: Data([0xA9, 0x0B] + bytes), name: nil)
        }
    }

    /// CoreBluetooth's `Data` may be a slice that doesn't start at 0.
    @Test func readsSlices() {
        #expect(PlugAdvertisement(manufacturerData: (Data([1, 2, 3]) + data()).dropFirst(3), name: nil)?.mac == "aabbcc001122")
    }
}
