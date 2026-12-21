import SwiftUI

/// Sheet listing every lamp in range; tapping one switches to it.
struct LampPickerView: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lamp.nearbyLamps) { nearby in
                        Button {
                            lamp.select(nearby.id)
                            dismiss()
                        } label: {
                            LampRow(
                                name: lamp.displayName(for: nearby),
                                rssi: nearby.rssi,
                                isCurrent: nearby.id == lamp.currentLampID
                            )
                        }
                        .tint(.primary)
                    }
                    if lamp.nearbyLamps.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching for lamps…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("The code after the name is unique to each lamp. The closest lamp has the strongest signal. Lamps on firmware 0.1.0 show no code until they are updated.")
                }
            }
            .navigationTitle("Lamps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { lamp.startBrowsing() }
        .onDisappear { lamp.stopBrowsing() }
    }
}

private struct LampRow: View {
    let name: String
    let rssi: Int?
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud.fill")
                .foregroundStyle(.tint)
            Text(name)
            Spacer()
            if isCurrent {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            if let rssi {
                Image(systemName: "cellularbars", variableValue: Self.signalLevel(rssi))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Self.signalLabel(rssi))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Maps dBm to 0…1: about -90 dBm (far) to -50 dBm (next to the phone).
    private static func signalLevel(_ rssi: Int) -> Double {
        min(1, max(0.05, Double(rssi + 90) / 40))
    }

    private static func signalLabel(_ rssi: Int) -> String {
        switch signalLevel(rssi) {
        case 0.66...: "Strong signal"
        case 0.33...: "Medium signal"
        default: "Weak signal"
        }
    }
}
