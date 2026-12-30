import Foundation
import Testing
@testable import OhmKit

@Suite struct PlugReadingTests {
    @Test func computerPowerState() {
        func state(_ on: Bool?, _ watts: Double?) -> ComputerPowerState {
            ComputerPowerState(reading: PlugReading(isOn: on, powerWatts: watts))
        }
        #expect(state(false, 0) == .unpowered)
        #expect(state(true, 1.2) == .standby)
        #expect(state(true, 106.5) == .running)
        #expect(state(nil, nil) == .unknown)
        #expect(state(true, nil) == .unknown)
    }

    @Test func missingFieldsStayNil() throws {
        let status = try JSONDecoder().decode(ShellySwitchStatus.self, from: Data(#"{"id":0,"output":false}"#.utf8))
        #expect(PlugReading(status: status) == PlugReading(isOn: false))
    }

    @Test func warnsOnlyForAPCThatMayBeRunning() {
        var device = SmartDevice(id: "a", name: "PC", model: "Plug", capabilities: [], powersPC: true, homeAssistantID: "h")
        #expect(device.wouldCutRunningPC(PlugReading(isOn: true, powerWatts: 100)))
        #expect(device.wouldCutRunningPC(PlugReading(isOn: true, powerWatts: nil)), "no wattage: it may be running")
        #expect(!device.wouldCutRunningPC(PlugReading(isOn: true, powerWatts: 2)))
        #expect(!device.wouldCutRunningPC(PlugReading(isOn: false, powerWatts: 0)))
        device.powersPC = false
        #expect(!device.wouldCutRunningPC(PlugReading(isOn: true, powerWatts: 100)))
    }
}
