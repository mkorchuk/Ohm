import Foundation

/// Adds a plug to Home Assistant by answering the forms of its Shelly integration.
/// Steps as in Home Assistant 2026.12 (`components/shelly/config_flow.py`).
struct HomeAssistantPairing: Sendable {
    enum Outcome: Sendable, Equatable { case added, alreadyThere }

    var client: HomeAssistantClient
    var sleep: @Sendable (Duration) async throws -> Void
    /// A plug that just joined Wi-Fi may need a moment before it answers.
    var connectAttempts = 4

    func add(host: String, password: String) async throws -> Outcome {
        var step = try await client.startSetup(of: "shelly")
        let flowID = step.flowID
        do {
            var failedConnections = 0
            // Far more rounds than it needs, so a form that keeps coming back can't loop forever.
            for _ in 0..<12 {
                try Task.checkCancellation()
                switch step.kind {
                case .done:
                    return .added
                case .aborted(reason: "already_configured"):
                    return .alreadyThere
                case .aborted(let reason):
                    throw PlugSetupError.homeAssistantRefused(reason)
                case .other(let type):
                    throw PlugSetupError.homeAssistantRefused(type)
                case .form(let name, let errors):
                    switch errors["base"] ?? errors.values.first {
                    case nil: break
                    case "invalid_auth": throw PlugSetupError.homeAssistantPasswordRejected
                    case "cannot_connect":
                        failedConnections += 1
                        guard failedConnections < connectAttempts else {
                            throw PlugSetupError.homeAssistantCannotReachPlug(address: host)
                        }
                        try await sleep(.seconds(3))
                    case let error?: throw PlugSetupError.homeAssistantRefused(error)
                    }
                    guard let flowID, let input = input(for: name, fields: step.fields, host: host, password: password) else {
                        throw PlugSetupError.homeAssistantRefused(name)
                    }
                    step = try await answer(flowID, with: input)
                }
            }
            throw PlugSetupError.homeAssistantRefused("too many steps")
        } catch {
            await giveUp(flowID, after: error)
            throw error
        }
    }

    private func input(for step: String, fields: [String], host: String, password: String) -> [String: JSONValue]? {
        // The port has a default, but older versions of the form want it spelled out.
        let address: [String: JSONValue] = ["host": .string(host), "port": 80]
        switch step {
        // A list of devices Home Assistant found, or (in older versions) the address itself.
        case "user": return fields.contains("host") ? address : ["device": "manual"]
        case "user_manual": return address
        case "credentials": return ["password": .string(password)]
        default: return nil
        }
    }

    private func answer(_ flowID: String, with input: [String: JSONValue]) async throws -> SetupStep {
        do {
            return try await client.continueSetup(flowID, with: input)
        } catch HomeAssistantError.http(let status, _) where input["password"] != nil {
            // The message may quote what was sent.
            throw HomeAssistantError.http(status: status, message: nil)
        }
    }

    /// Closes the unfinished setup in Home Assistant. In its own task, so it also happens when
    /// this one was cancelled.
    private func giveUp(_ flowID: String?, after error: Error) async {
        guard let flowID else { return }
        if case HomeAssistantError.unreachable = error { return }
        await Task { try? await client.cancelSetup(flowID) }.value
    }
}
