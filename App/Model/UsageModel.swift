import Foundation
import Observation
import OhmKit

/// Power and energy history for one device.
@Observable
final class UsageModel {
    enum State: Equatable { case idle, loading, loaded, failed(String) }

    let device: SmartDevice
    private let client: HomeAssistantClient
    let timeZone: TimeZone

    private(set) var history = UsageHistory()
    private(set) var state: State = .idle

    init(device: SmartDevice, client: HomeAssistantClient, timeZone: TimeZone) {
        self.device = device
        self.client = client
        self.timeZone = timeZone
    }

    func refreshIfNeeded() async {}
    func refresh() async {}

    func todayKWh(now: Date = Date()) -> Double? { nil }
}
