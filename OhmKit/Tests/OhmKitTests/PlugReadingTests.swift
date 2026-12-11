import Foundation
import Testing
@testable import OhmKit

@Suite struct PlugReadingTests {
    @Test func decodesRealPCPlugStatus() throws {
        let reading = PlugReading(dataPoints: try Fixtures.decodeStatus())
        #expect(reading.isOn == true)
        #expect(reading.powerWatts == 106.5)
        #expect(reading.voltageVolts == 235.2)
        #expect(reading.currentAmps == 0.524)
        #expect(reading.energyKWh == 0.053)
        #expect(reading.countdownSeconds == 0)
        #expect(reading.powerOnBehavior == .lastState)
        #expect(reading.faultCode == 0)
    }

    @Test func usesScalesFromSpecification() throws {
        let points = [TuyaDataPoint(code: "cur_power", value: .int(1065))]
        var spec = try Fixtures.decodeSpecification()
        let index = try #require(spec.status.firstIndex { $0.code == "cur_power" })
        spec.status[index].values = #"{"unit":"W","scale":0}"#
        #expect(PlugReading(dataPoints: points, specification: spec).powerWatts == 1065)
    }

    @Test func specificationParsesIntegerSpecs() throws {
        let spec = try Fixtures.decodeSpecification()
        #expect(spec.category == "cz")
        #expect(spec.statusItem("add_ele")?.integerSpec?.scale == 3)
        #expect(spec.statusItem("cur_current")?.integerSpec?.unit == "mA")
        #expect(spec.statusItem("switch_1")?.integerSpec == nil)
        #expect(spec.statusItem("countdown_1")?.integerSpec?.max == 86400)
    }

    @Test func missingDataPointsStayNil() {
        let reading = PlugReading(dataPoints: [TuyaDataPoint(code: "switch_1", value: .bool(false))])
        #expect(reading.isOn == false)
        #expect(reading.powerWatts == nil)
        #expect(reading.powerOnBehavior == nil)
    }

    @Test(arguments: [
        ("0", PlugReading.PowerOnBehavior.off), ("1", .on), ("2", .lastState),
        ("power_off", .off), ("power_on", .on), ("last", .lastState),
    ])
    func powerOnBehaviorAcceptsOldAndNewValues(raw: String, expected: PlugReading.PowerOnBehavior) {
        let reading = PlugReading(dataPoints: [TuyaDataPoint(code: "relay_status", value: .string(raw))])
        #expect(reading.powerOnBehavior == expected)
    }

    @Test func computerPowerState() {
        func state(_ on: Bool?, _ watts: Double?) -> ComputerPowerState {
            var r = PlugReading(dataPoints: [])
            r.isOn = on
            r.powerWatts = watts
            return ComputerPowerState(reading: r)
        }
        #expect(state(false, 0) == .unpowered)
        #expect(state(true, 1.2) == .standby)
        #expect(state(true, 106.5) == .running)
        #expect(state(nil, nil) == .unknown)
        #expect(state(true, nil) == .unknown)
    }

    @Test func smartDeviceCapabilitiesFromSpecification() throws {
        let info = TuyaDeviceInfo(id: Fixtures.deviceID, name: "PC", online: true, category: nil, productName: nil, icon: nil)
        let device = SmartDevice(info: info, specification: try Fixtures.decodeSpecification())
        #expect(device.capabilities == [.switchable, .metering, .countdown])
        #expect(device.category == "cz")
        #expect(device.isOnline)
    }
}
