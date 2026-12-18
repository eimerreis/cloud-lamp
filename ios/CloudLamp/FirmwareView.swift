import SwiftUI

/// Settings sheet section for lamp firmware: installed version, latest release
/// and the BLE update itself.
struct FirmwareView: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(FirmwareUpdater.self) private var updater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Installed", value: installedLabel)
                    LabeledContent("Latest release") {
                        latestLabel
                    }
                } header: {
                    Text("Firmware")
                } footer: {
                    if lamp.isConnected, lamp.supportsFirmwareUpdate == false {
                        Text("This lamp's firmware cannot be updated from the app yet. Flash it once over USB (see README).")
                    }
                }

                UpdateSection()

                if let notes = updater.latestRelease?.notes, !notes.isEmpty, updater.isUpdateAvailable {
                    Section("What's new") {
                        Text((try? AttributedString(
                            markdown: notes,
                            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                        )) ?? AttributedString(notes))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Firmware")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(updater.phase.isBusy)
                }
            }
            .refreshable { await updater.checkForUpdate() }
            .task {
                lamp.refreshOTAStatus()
                if updater.check == .notChecked { await updater.checkForUpdate() }
            }
        }
        .interactiveDismissDisabled(updater.phase.isBusy)
    }

    private var installedLabel: String {
        guard lamp.isConnected else { return "Not connected" }
        return lamp.firmwareVersion ?? "Unknown"
    }

    @ViewBuilder
    private var latestLabel: some View {
        switch updater.check {
        case .notChecked, .checking:
            ProgressView()
        case .noRelease:
            Text("None published")
        case .available(let release):
            Text(release.version)
        case .failed:
            Button("Retry") { Task { await updater.checkForUpdate() } }
        }
    }
}

private struct UpdateSection: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(FirmwareUpdater.self) private var updater

    var body: some View {
        switch updater.phase {
        case .idle:
            idleContent

        case .downloading, .starting, .sending, .finishing, .rebooting:
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(progressTitle)
                        .font(.headline)
                    ProgressView(value: updater.phase == .downloading ? nil : updater.progress)
                    Text("Keep the app open and the phone near the lamp.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if updater.phase != .rebooting {
                    Button("Cancel", role: .destructive) { updater.cancel() }
                }
            }

        case .done(let version):
            Section {
                Label("Updated to \(version)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("OK") { updater.reset() }
            }

        case .failed(let message, let needsReplug):
            Section {
                Label(needsReplug ? "Re-plug the lamp to allow the update" : "Update failed",
                      systemImage: needsReplug ? "powerplug" : "exclamationmark.triangle.fill")
                    .foregroundStyle(needsReplug ? Color.orange : Color.red)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Retry") { Task { await updater.install() } }
                    .disabled(!lamp.isConnected || updater.latestRelease == nil)
                Button("Close") { updater.reset() }
            }
        }
    }

    @ViewBuilder
    private var idleContent: some View {
        if let release = updater.latestRelease {
            if updater.isUpdateAvailable {
                Section {
                    Button {
                        Task { await updater.install() }
                    } label: {
                        Label("Install \(release.version)", systemImage: "arrow.down.circle")
                    }
                    .disabled(!lamp.isConnected)
                } footer: {
                    Text(windowHint)
                }
            } else if lamp.isConnected, lamp.supportsFirmwareUpdate == true, lamp.firmwareVersion != nil {
                Section {
                    Label("Up to date", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var progressTitle: String {
        switch updater.phase {
        case .downloading: "Downloading firmware"
        case .starting: "Preparing the lamp"
        case .sending: "Sending to the lamp · \(Int(updater.progress * 100))%"
        case .finishing: "Verifying on the lamp"
        case .rebooting: "Lamp is restarting"
        default: ""
        }
    }

    /// Explains the power-on update window, using the last status the lamp reported.
    private var windowHint: String {
        let base = "The lamp accepts updates only for a few minutes after it is plugged in."
        guard let status = lamp.otaStatus, let at = lamp.otaStatusReceivedAt else { return base }
        let remaining = status.windowRemaining - Int(Date().timeIntervalSince(at))
        if remaining > 0 {
            return "\(base) About \((remaining + 59) / 60) min left."
        }
        return "\(base) Unplug the lamp and plug it back in, then tap Install."
    }
}
