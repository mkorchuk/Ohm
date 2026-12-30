import Foundation

/// `GET /api/config`, the parts Ohm needs.
public struct HomeAssistantInfo: Decodable, Sendable, Equatable {
    public var version: String
    /// IANA name, e.g. `Europe/Warsaw`. Its days and months are the ones charts use.
    public var timeZone: String

    enum CodingKeys: String, CodingKey { case version, timeZone = "time_zone" }

    public init(version: String, timeZone: String) {
        self.version = version
        self.timeZone = timeZone
    }
}

/// One period of a sensor's recorded statistics.
public struct StatisticRow: Decodable, Sendable, Equatable {
    public var start: Date
    public var end: Date
    /// Energy used in the period (kWh). It already accounts for the plug's counter resetting.
    public var change: Double?
    /// Power (W).
    public var mean: Double?
    public var min: Double?
    public var max: Double?

    public init(start: Date, end: Date, change: Double? = nil, mean: Double? = nil, min: Double? = nil, max: Double? = nil) {
        self.start = start
        self.end = end
        self.change = change
        self.mean = mean
        self.min = min
        self.max = max
    }
}

/// Where adding a device to Home Assistant stands: a form to answer, done, or given up.
public struct SetupStep: Decodable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case form(step: String, errors: [String: String])
        case done
        case aborted(reason: String)
        case other(String)
    }

    public var flowID: String?
    public var kind: Kind
    /// Names of the form's fields.
    public var fields: [String]

    enum CodingKeys: String, CodingKey { case type, flow_id, step_id, errors, reason, data_schema }

    public init(flowID: String?, kind: Kind, fields: [String] = []) {
        self.flowID = flowID
        self.kind = kind
        self.fields = fields
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        flowID = try c.decodeIfPresent(String.self, forKey: .flow_id)
        let schema = try? c.decodeIfPresent([JSONValue].self, forKey: .data_schema)
        fields = schema?.compactMap { $0["name"]?.stringValue } ?? []
        switch try c.decode(String.self, forKey: .type) {
        case "form":
            kind = .form(
                step: try c.decodeIfPresent(String.self, forKey: .step_id) ?? "",
                errors: (try? c.decodeIfPresent([String: String].self, forKey: .errors)) ?? [:]
            )
        case "create_entry": kind = .done
        case "abort": kind = .aborted(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "unknown")
        case let type: kind = .other(type)
        }
    }
}

/// One entity of Home Assistant's Shelly integration, as `template` reports it.
struct ShellyEntity: Decodable, Sendable, Equatable {
    var entity: String
    var state: String
    var deviceClass: String?
    var device: String
    var name: String?
    var model: String?
    var modelID: String?
    /// `[["shelly", "<MAC>"]]`; a channel of a larger device has a suffix after the MAC.
    var identifiers: [[String]]

    /// Lists every Shelly entity as JSON. The REST API has no device list, so a template does it.
    static let template = """
    {% set ns = namespace(all=[]) %}\
    {% for e in integration_entities('shelly') if device_id(e) %}\
    {% set ns.all = ns.all + [{'entity': e, 'state': states(e), 'deviceClass': state_attr(e, 'device_class'), \
    'device': device_id(e), 'name': device_attr(e, 'name_by_user') or device_attr(e, 'name'), \
    'model': device_attr(e, 'model'), 'modelID': device_attr(e, 'model_id'), \
    'identifiers': device_attr(e, 'identifiers') | map('list') | list}] %}\
    {% endfor %}{{ ns.all | to_json }}
    """
}

/// A Shelly plug Home Assistant knows, ready to be added to Ohm.
public struct DiscoveredPlug: Sendable, Equatable, Identifiable {
    /// The plug's hardware address in lowercase. It stays the same if the plug is re-added.
    public var id: String
    /// Home Assistant's device ID. It changes if the plug is removed and added again.
    public var homeAssistantID: String
    public var name: String
    public var model: String
    public var powerSensor: String?
    public var energySensor: String?
    public var isAvailable: Bool

    public init(
        id: String, homeAssistantID: String, name: String, model: String,
        powerSensor: String?, energySensor: String?, isAvailable: Bool
    ) {
        self.id = id
        self.homeAssistantID = homeAssistantID
        self.name = name
        self.model = model
        self.powerSensor = powerSensor
        self.energySensor = energySensor
        self.isAvailable = isAvailable
    }

    /// Keeps plugs only: no other Shelly devices, and no first-generation plugs (`SH…` models),
    /// which don't understand these commands.
    static func plugs(from entities: [ShellyEntity]) -> [DiscoveredPlug] {
        Dictionary(grouping: entities, by: \.device).compactMap { device, entities -> DiscoveredPlug? in
            guard let first = entities.first,
                  let model = first.model, model.localizedCaseInsensitiveContains("plug"),
                  first.modelID?.uppercased().hasPrefix("SH") != true,
                  let mac = first.identifiers.first(where: { $0.first == "shelly" })?.last,
                  mac.count == 12, mac.allSatisfy(\.isHexDigit),
                  let relay = entities.first(where: { $0.entity.hasPrefix("switch.") })
            else { return nil }
            func sensor(_ deviceClass: String) -> String? {
                entities.map { $0 }
                    .filter { $0.entity.hasPrefix("sensor.") && $0.deviceClass == deviceClass && !$0.entity.contains("returned") }
                    .map(\.entity).min()
            }
            return DiscoveredPlug(
                id: mac.lowercased(),
                homeAssistantID: device,
                name: first.name ?? model,
                model: model,
                powerSensor: sensor("power"),
                energySensor: sensor("energy"),
                isAvailable: relay.state != "unavailable"
            )
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}
