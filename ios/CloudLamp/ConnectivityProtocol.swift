import CoreBluetooth
import Foundation

/// Optional Wi-Fi + MQTT (Home Assistant) link. Wire format: README "Smart home".
enum ConnectivityUUID {
    static let service = CBUUID(string: "5F4B0200-5D81-40A3-AF81-42B35BD4E614")
    /// Write-only JSON settings. Absent keys stay unchanged; `"ssid":""` turns networking off.
    static let config = CBUUID(string: "5F4B0201-5D81-40A3-AF81-42B35BD4E614")
    /// Read/notify JSON status, never contains passwords.
    static let status = CBUUID(string: "5F4B0202-5D81-40A3-AF81-42B35BD4E614")
}

/// Settings sent to the lamp. Nil fields are left out, so the lamp keeps its stored value.
struct ConnectivityConfig: Encodable, Equatable {
    var ssid: String?
    var wifiPass: String?
    var mqttHost: String?
    var mqttPort: Int?
    var mqttUser: String?
    var mqttPass: String?

    static let turnOff = ConnectivityConfig(ssid: "")
}

/// What the lamp reports about its Wi-Fi and MQTT link.
struct ConnectivityStatus: Decodable, Equatable {
    enum Link: String, Decodable {
        case off, connecting, connected, failed
    }

    var wifi: Link
    var ssid: String?
    var ip: String?
    var mqtt: Link
    /// "auth" or "unreachable" while `mqtt == .failed`.
    var mqttError: String?
    var mqttHost: String?
    var mqttPort: Int?
    var mqttUser: String?
    var hasWifiPass: Bool
    var hasMqttPass: Bool
    /// "invalid_config" when the last settings write was rejected.
    var error: String?

    var isConfigured: Bool { ssid != nil }

    static let off = ConnectivityStatus(wifi: .off, mqtt: .off, hasWifiPass: false, hasMqttPass: false)
}
