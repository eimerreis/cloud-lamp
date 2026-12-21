import SwiftUI

/// Sheet for putting the lamp on Wi-Fi and connecting it to an MQTT broker,
/// so it shows up in Home Assistant. Passwords go straight to the lamp and are
/// never stored by the app.
struct SmartHomeView: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(\.dismiss) private var dismiss

    @State private var ssid = ""
    @State private var wifiPass = ""
    @State private var mqttHost = ""
    @State private var mqttPort = "1883"
    @State private var mqttUser = ""
    @State private var mqttPass = ""
    @State private var didPrefill = false
    @State private var confirmTurnOff = false

    var body: some View {
        NavigationStack {
            Group {
                if lamp.supportsConnectivity == false {
                    ContentUnavailableView(
                        "Update the lamp first",
                        systemImage: "arrow.down.circle",
                        description: Text("Smart Home needs lamp firmware 0.3.0 or newer. Update it under ⋯ → Firmware.")
                    )
                } else {
                    form
                }
            }
            .navigationTitle("Smart Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if lamp.supportsConnectivity == true {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .disabled(!canSave)
                    }
                }
            }
        }
        .onAppear(perform: prefill)
        .onChange(of: lamp.connectivity) { prefill() }
    }

    private var form: some View {
        Form {
            if let status = lamp.connectivity, status.isConfigured {
                Section("Status") {
                    StatusRow(title: "Wi-Fi", detail: wifiDetail(status), tone: tone(status.wifi))
                    if status.mqttHost != nil {
                        StatusRow(title: "Home Assistant", detail: mqttDetail(status), tone: tone(status.mqtt))
                    }
                }
            }

            Section {
                LabeledField("Network") {
                    TextField("Name", text: $ssid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledField("Password") {
                    SecureField(lamp.connectivity?.hasWifiPass == true ? "Saved" : "Required", text: $wifiPass)
                }
            } header: {
                Text("Wi-Fi")
            } footer: {
                Text("2.4 GHz networks only. The lamp stays fully usable over Bluetooth.")
            }

            Section {
                LabeledField("Host") {
                    TextField("homeassistant.local", text: $mqttHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                LabeledField("Port") {
                    TextField("1883", text: $mqttPort)
                        .keyboardType(.numberPad)
                }
                LabeledField("Username") {
                    TextField("Optional", text: $mqttUser)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledField("Password") {
                    SecureField(lamp.connectivity?.hasMqttPass == true ? "Saved" : "Optional", text: $mqttPass)
                }
            } header: {
                Text("MQTT broker")
            } footer: {
                Text("In Home Assistant, install the Mosquitto broker and the MQTT integration. The lamp then appears on its own.")
            }

            if let error = lamp.connectivity?.error, error == "invalid_config" {
                Section {
                    Label("The lamp rejected these settings. Check the network name and port.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if lamp.connectivity?.isConfigured == true {
                Section {
                    Button("Turn off Wi-Fi", role: .destructive) { confirmTurnOff = true }
                } footer: {
                    Text("Removes the Wi-Fi and broker settings from the lamp.")
                }
                .confirmationDialog("Turn off Wi-Fi?", isPresented: $confirmTurnOff, titleVisibility: .visible) {
                    Button("Turn off Wi-Fi", role: .destructive) {
                        lamp.configureConnectivity(.turnOff)
                        clearFields()
                    }
                } message: {
                    Text("The lamp leaves Home Assistant and keeps working over Bluetooth.")
                }
            }
        }
        .disabled(!lamp.isConnected)
    }

    // MARK: - Actions

    private var canSave: Bool {
        guard lamp.isConnected, !ssid.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return mqttHost.isEmpty || port != nil
    }

    private var port: Int? {
        guard let value = Int(mqttPort), (1...65535).contains(value) else { return nil }
        return value
    }

    private func save() {
        let host = mqttHost.trimmingCharacters(in: .whitespaces)
        lamp.configureConnectivity(ConnectivityConfig(
            ssid: ssid.trimmingCharacters(in: .whitespaces),
            // Empty password fields keep what the lamp has stored.
            wifiPass: wifiPass.isEmpty ? nil : wifiPass,
            mqttHost: host,
            mqttPort: host.isEmpty ? nil : port,
            mqttUser: mqttUser,
            mqttPass: mqttPass.isEmpty ? nil : mqttPass
        ))
        wifiPass = ""
        mqttPass = ""
    }

    private func prefill() {
        guard !didPrefill, let status = lamp.connectivity else { return }
        didPrefill = true
        ssid = status.ssid ?? ""
        mqttHost = status.mqttHost ?? ""
        mqttPort = String(status.mqttPort ?? 1883)
        mqttUser = status.mqttUser ?? ""
    }

    private func clearFields() {
        ssid = ""
        wifiPass = ""
        mqttHost = ""
        mqttPort = "1883"
        mqttUser = ""
        mqttPass = ""
    }

    // MARK: - Status text

    private func wifiDetail(_ status: ConnectivityStatus) -> String {
        let name = status.ssid ?? ""
        switch status.wifi {
        case .connected: return status.ip.map { "Connected to \(name) · \($0)" } ?? "Connected to \(name)"
        case .connecting: return "Joining \(name)…"
        case .failed: return "Can't join \(name). Check the name and password."
        case .off: return "Off"
        }
    }

    private func mqttDetail(_ status: ConnectivityStatus) -> String {
        switch status.mqtt {
        case .connected: return "Connected to \(status.mqttHost ?? "broker")"
        case .connecting: return status.wifi == .connected ? "Connecting…" : "Waiting for Wi-Fi"
        case .failed:
            return status.mqttError == "auth"
                ? "Broker refused the login. Check username and password."
                : "Can't reach \(status.mqttHost ?? "the broker"). Check host and port."
        case .off: return "Off"
        }
    }

    private func tone(_ link: ConnectivityStatus.Link) -> StatusRow.Tone {
        switch link {
        case .connected: .good
        case .connecting: .pending
        case .failed: .bad
        case .off: .neutral
        }
    }
}

/// Form row with a fixed label, so filled-in fields stay identifiable.
private struct LabeledField<Field: View>: View {
    let title: String
    @ViewBuilder let field: Field

    init(_ title: String, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        LabeledContent(title) {
            field.multilineTextAlignment(.trailing)
        }
    }
}

private struct StatusRow: View {
    enum Tone { case good, pending, bad, neutral }

    let title: String
    let detail: String
    let tone: Tone

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch tone {
        case .good: "checkmark.circle.fill"
        case .pending: "clock"
        case .bad: "exclamationmark.triangle.fill"
        case .neutral: "circle"
        }
    }

    private var color: Color {
        switch tone {
        case .good: .green
        case .pending: .secondary
        case .bad: .orange
        case .neutral: .secondary
        }
    }
}
