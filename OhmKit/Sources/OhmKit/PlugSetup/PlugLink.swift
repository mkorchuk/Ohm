import Foundation

/// Calls a plug's own methods directly, without Home Assistant. Bluetooth in the app, a fake in tests.
public protocol PlugLink: Sendable {
    /// Runs one method and returns its result (`.null` if it has none).
    func call(_ method: String, params: [String: JSONValue]?, timeout: Duration) async throws -> JSONValue
    /// Hangs up. The next call connects again.
    func close() async
}

public enum PlugLinkError: Error, Equatable, Sendable {
    case bluetoothOff
    /// Out of range, unplugged, or the plug hung up.
    case disconnected
    case timedOut
    /// The plug no longer allows setup over Bluetooth.
    case setupClosed
    case badResponse
    /// The plug understood the call and refused it. Calls that carry a password have no
    /// message, because the plug may quote the value it didn't like.
    case refused(method: String, code: Int, message: String?)
}

extension PlugLinkError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .bluetoothOff:
            "Bluetooth is off. Turn it on and try again."
        case .disconnected:
            "Lost the Bluetooth connection to the plug. Keep this device close to it and try again."
        case .timedOut:
            "The plug didn't answer over Bluetooth in time. Move closer and try again."
        case .setupClosed:
            "The plug no longer accepts setup over Bluetooth. Unplug it, plug it back in and start again. If that doesn't help, factory reset it."
        case .badResponse:
            "The plug sent an unexpected answer."
        case .refused(let method, let code, let message):
            "The plug refused \(method): \(message ?? "error \(code)")"
        }
    }
}

/// The three Bluetooth characteristics Shelly's calls go through.
public enum PlugCharacteristic: String, Sendable, CaseIterable {
    case data = "5f6d4f53-5f52-5043-5f64-6174615f5f5f"
    case txControl = "5f6d4f53-5f52-5043-5f74-785f63746c5f"
    case rxControl = "5f6d4f53-5f52-5043-5f72-785f63746c5f"

    public static let service = "5f6d4f53-5f52-5043-5f53-56435f49445f"
}

/// Raw reads and writes on a connected plug. Every call must end by itself (answer, error or timeout).
public protocol PlugChannel: Sendable {
    /// Does nothing if already connected.
    func connect() async throws
    /// Splits `data` into several writes when it's too long for one.
    func write(_ data: Data, to characteristic: PlugCharacteristic) async throws
    func read(_ characteristic: PlugCharacteristic) async throws -> Data
    /// Must also work from a cancelled task.
    func disconnect() async
}

/// How calls are packed: JSON, with its length sent separately as 4 big-endian bytes.
enum PlugFrame {
    /// Far more than any answer setup needs. Stops a plug that never finishes one.
    static let maxLength = 64 * 1024

    static func header(_ length: Int) -> Data {
        withUnsafeBytes(of: UInt32(length).bigEndian) { Data($0) }
    }

    static func length(_ header: Data) throws -> Int {
        guard header.count >= 4 else { throw PlugLinkError.badResponse }
        return header.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    }

    static func request(id: Int, method: String, params: [String: JSONValue]?) throws -> Data {
        var object: [String: JSONValue] = ["id": .int(id), "method": .string(method)]
        object["params"] = params.map { .object($0) }
        return try JSONEncoder().encode(JSONValue.object(object))
    }

    /// The result in an answer, or nil if the frame belongs to something else (a notification,
    /// or an earlier call).
    static func result(in frame: Data, id: Int, method: String) throws -> JSONValue? {
        guard let answer = try? JSONDecoder().decode(JSONValue.self, from: frame), case .object = answer else {
            throw PlugLinkError.badResponse
        }
        guard answer["id"]?.intValue == id else { return nil }
        if let error = answer["error"], error != .null {
            throw PlugLinkError.refused(method: method, code: error["code"]?.intValue ?? 0, message: error["message"]?.stringValue)
        }
        return answer["result"] ?? .null
    }
}

/// Shelly's calls over a `PlugChannel`, one at a time.
public actor PlugRPC: PlugLink {
    private let channel: any PlugChannel
    private let pollInterval: Duration
    private var lastID = 0
    private var isBusy = false

    public init(channel: any PlugChannel, pollInterval: Duration = .milliseconds(100)) {
        self.channel = channel
        self.pollInterval = pollInterval
    }

    public func call(_ method: String, params: [String: JSONValue]?, timeout: Duration) async throws -> JSONValue {
        while isBusy { try await Task.sleep(for: pollInterval) }
        isBusy = true
        defer { isBusy = false }

        lastID += 1
        let id = lastID
        let request = try PlugFrame.request(id: id, method: method, params: params)
        do {
            try await channel.connect()
            let deadline = ContinuousClock.now + timeout
            try await channel.write(PlugFrame.header(request.count), to: .txControl)
            try await channel.write(request, to: .data)
            while true {
                let frame = try await receive(before: deadline)
                if let result = try PlugFrame.result(in: frame, id: id, method: method) { return result }
            }
        } catch let error as PlugLinkError {
            if case .refused = error { throw error }
            await channel.disconnect()
            throw error
        } catch {
            // Half a call is stuck in the plug: it sends nothing new until the old answer is
            // read. Hanging up clears that.
            await channel.disconnect()
            throw error
        }
    }

    public func close() async {
        await channel.disconnect()
    }

    private func receive(before deadline: ContinuousClock.Instant) async throws -> Data {
        var length = 0
        while true {
            try check(deadline)
            length = try PlugFrame.length(try await channel.read(.rxControl))
            if length > 0 { break }
            try await Task.sleep(for: pollInterval) // The answer isn't ready yet.
        }

        var frame = Data()
        while frame.count < length {
            try check(deadline)
            let chunk = try await channel.read(.data)
            if chunk.isEmpty {
                if !frame.isEmpty { break }
                try await Task.sleep(for: pollInterval)
                continue
            }
            frame.append(chunk)
            guard frame.count <= PlugFrame.maxLength else { throw PlugLinkError.badResponse }
        }
        // Some firmware announces a wrong length but sends a complete answer, so a short frame
        // is fine as long as it parses (`PlugFrame.result` checks).
        return Data(frame.prefix(length))
    }

    private func check(_ deadline: ContinuousClock.Instant) throws {
        try Task.checkCancellation()
        if ContinuousClock.now >= deadline { throw PlugLinkError.timedOut }
    }
}
