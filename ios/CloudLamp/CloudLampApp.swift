import SwiftUI

@main
struct CloudLampApp: App {
    @State private var lamp: LampConnection
    @State private var firmware: FirmwareUpdater
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let lamp = LampConnection()
        _lamp = State(initialValue: lamp)
        _firmware = State(initialValue: FirmwareUpdater(lamp: lamp))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(lamp)
                .environment(firmware)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: lamp.ensureConnected()
            case .background: lamp.persistCache()
            default: break
            }
        }
    }
}
