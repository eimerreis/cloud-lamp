import SwiftUI

@main
struct CloudLampApp: App {
    @State private var lamp = LampConnection()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(lamp)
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
