import Foundation

/// A fake connected lamp for App Store screenshots in the simulator, which has no Bluetooth.
///
/// Debug builds only. Launch with `-demoLamp <preset>`, where preset is one of
/// `warm`, `gradient`, `drift`, `sleep`, `firmware`, `off`, `smarthome`. Release builds always return nil.
struct DemoLamp {
    /// Preset of the current launch, nil outside screenshot mode.
    static let preset: String? = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-demoLamp") else { return nil }
        return arguments.indices.contains(flag + 1) ? arguments[flag + 1] : "warm"
        #else
        return nil
        #endif
    }()

    /// The `sleep` preset scrolls to the sleep timer at the bottom of the list.
    static var scrollsToBottom: Bool { preset == "sleep" }
    /// The `firmware` preset opens the firmware sheet with an update available.
    static var opensFirmware: Bool { preset == "firmware" }
    /// The `smarthome` preset opens the Smart Home sheet with a connected lamp.
    static var opensSmartHome: Bool { preset == "smarthome" }

    let name: String
    let firmwareVersion: String
    let state: LampState
    let connectivity: ConnectivityStatus

    static func fromLaunchArguments() -> DemoLamp? {
        preset.map(DemoLamp.init(preset:))
    }

    private init(preset: String) {
        name = "Cloud Lamp"
        // Older than the latest release, so the firmware sheet offers an update.
        firmwareVersion = preset == "firmware" ? "0.0.1" : "0.1.0"

        var state = LampState()
        switch preset {
        case "gradient":
            state.mode = .gradient
            state.brightness = 170
            state.colorA = RGB(r: 255, g: 94, b: 120)
            state.colorB = RGB(r: 90, g: 110, b: 255)
        case "drift":
            state.mode = .drift
            state.brightness = 140
            state.speed = 70
            state.colorA = RGB(r: 40, g: 200, b: 190)
            state.colorB = RGB(r: 150, g: 70, b: 255)
        case "off":
            state.power = false
        case "sleep":
            state.mode = .candle
            state.brightness = 60
            state.colorA = RGB(r: 255, g: 120, b: 40)
            state.sleepEnd = Date().addingTimeInterval(30 * 60)
        default:
            state.mode = .solid
            state.brightness = 150
            state.colorA = RGB(r: 255, g: 150, b: 70)
        }
        self.state = state
        connectivity = preset == "smarthome"
            ? ConnectivityStatus(
                wifi: .connected, ssid: "Home", ip: "192.168.1.42", mqtt: .connected,
                mqttHost: "homeassistant.local", mqttPort: 1883, mqttUser: "cloudlamp",
                hasWifiPass: true, hasMqttPass: true
            )
            : .off
    }
}
