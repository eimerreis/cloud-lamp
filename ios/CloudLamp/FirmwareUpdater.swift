import Foundation
import Observation
import UIKit

/// Checks GitHub for new lamp firmware and installs it over BLE.
///
/// Flow: download + verify image -> `begin(size, sha256)` -> stream sequenced
/// chunks with write-without-response flow control -> wait until the lamp has
/// received every byte -> `commit` -> lamp verifies, activates and reboots ->
/// reconnect and compare the reported version.
@MainActor
@Observable
final class FirmwareUpdater {
    enum Phase: Equatable {
        case idle
        case downloading
        case starting
        case sending
        case finishing
        case rebooting
        case done(version: String)
        case failed(message: String, needsReplug: Bool)

        var isBusy: Bool {
            switch self {
            case .downloading, .starting, .sending, .finishing, .rebooting: true
            case .idle, .done, .failed: false
            }
        }
    }

    enum CheckState: Equatable {
        case notChecked
        case checking
        case noRelease
        case available(FirmwareRelease)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var check: CheckState = .notChecked
    /// Bytes the lamp confirmed / total image size.
    private(set) var progress: Double = 0

    var latestRelease: FirmwareRelease? {
        if case .available(let release) = check { return release }
        return nil
    }

    var isUpdateAvailable: Bool {
        guard let latestRelease, lamp.supportsFirmwareUpdate == true else { return false }
        return FirmwareVersion.isNewer(latestRelease.version, than: lamp.firmwareVersion)
    }

    // MARK: Private state

    @ObservationIgnored private let lamp: LampConnection
    @ObservationIgnored private var image: FirmwareImage?
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var sequence: UInt16 = 0
    @ObservationIgnored private var chunkLength = 0
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var lastActivity = Date()
    /// Set once the lamp dropped the connection to reboot into the new firmware.
    @ObservationIgnored private var rebootDisconnectSeen = false

    /// How long the lamp may stay silent before the transfer is given up.
    private let stallTimeout: TimeInterval = 25
    /// How long to wait for the lamp to come back after rebooting.
    private let rebootTimeout: TimeInterval = 60

    init(lamp: LampConnection) {
        self.lamp = lamp
        lamp.otaDelegate = self
    }

    // MARK: - Public API

    func checkForUpdate() async {
        guard check != .checking else { return }
        check = .checking
        do {
            if let release = try await FirmwareRelease.fetchLatest() {
                check = .available(release)
            } else {
                check = .noRelease
            }
        } catch {
            check = .failed(error.localizedDescription)
        }
    }

    func install() async {
        guard !phase.isBusy, let release = latestRelease else { return }
        guard lamp.isConnected, lamp.supportsFirmwareUpdate == true else {
            return fail("Connect to the lamp first.")
        }

        phase = .downloading
        progress = 0
        setKeepAwake(true)
        do {
            if image?.version != release.version {
                image = try await release.download()
            }
        } catch {
            return fail(error.localizedDescription)
        }
        start()
    }

    /// Clears a finished or failed update so the section shows the normal state again.
    func reset() {
        guard !phase.isBusy else { return }
        phase = .idle
        progress = 0
    }

    func cancel() {
        guard phase.isBusy else { return }
        if phase == .starting || phase == .sending || phase == .finishing {
            lamp.otaWriteControl(OTARequest.abort)
        }
        fail("The update was cancelled. The lamp keeps its current firmware.")
    }

    // MARK: - Transfer

    private func start() {
        guard let image else { return }
        guard let maxWrite = lamp.otaMaxWriteLength, maxWrite > OTARequest.chunkHeaderLength else {
            return fail(OTALampError.disconnected.message, retryHint: true)
        }
        chunkLength = maxWrite - OTARequest.chunkHeaderLength
        offset = 0
        sequence = 0
        phase = .starting
        touch()
        startWatchdog()
        if !lamp.otaWriteControl(OTARequest.begin(size: image.data.count, sha256: image.sha256)) {
            fail(OTALampError.disconnected.message, retryHint: true)
        }
    }

    /// Sends chunks while CoreBluetooth has room; resumes from `lampIsReadyForOTAData`.
    private func pump() {
        guard phase == .sending, let image else { return }
        let data = image.data
        while offset < data.count, lamp.otaCanSendData {
            let end = min(offset + chunkLength, data.count)
            let chunk = OTARequest.chunk(sequence: sequence, payload: data.subdata(in: offset..<end))
            guard lamp.otaWriteData(chunk) else { break }
            offset = end
            sequence &+= 1
        }
        // Commit is sent once the lamp reports every byte as received.
    }

    private func handle(_ status: OTAStatus) {
        guard let image else { return }
        switch phase {
        case .starting:
            if status.state == .receiving, status.total == image.data.count, status.received == 0 {
                touch()
                phase = .sending
                pump()
            } else if status.state == .failed {
                fail(lampError: status.error)
            }

        case .sending:
            if status.state == .failed { return fail(lampError: status.error) }
            guard status.state == .receiving else { return }
            touch()
            progress = Double(status.received) / Double(max(status.total, 1))
            if status.received == image.data.count {
                phase = .finishing
                lamp.otaWriteControl(OTARequest.commit)
            }

        case .finishing:
            if status.state == .rebooting {
                touch()
                progress = 1
                rebootDisconnectSeen = false
                phase = .rebooting
            } else if status.state == .failed {
                fail(lampError: status.error)
            }

        default:
            break
        }
    }

    private func fail(lampError: OTALampError?) {
        let error = lampError ?? .unknown
        fail(error.message, needsReplug: error == .windowClosed, retryHint: error != .windowClosed)
    }

    private func fail(_ message: String, needsReplug: Bool = false, retryHint: Bool = false) {
        watchdog?.cancel()
        watchdog = nil
        setKeepAwake(false)
        let text = retryHint ? "\(message) The lamp keeps its current firmware. Tap Retry." : message
        phase = .failed(message: text, needsReplug: needsReplug)
    }

    private func finish() {
        watchdog?.cancel()
        watchdog = nil
        setKeepAwake(false)
        let expected = image?.version ?? ""
        if let installed = lamp.firmwareVersion, installed != expected {
            phase = .failed(
                message: "The lamp restarted with version \(installed) instead of \(expected). It may have rolled back to its previous firmware.",
                needsReplug: false
            )
        } else {
            phase = .done(version: expected)
        }
    }

    // MARK: - Watchdog

    private func touch() { lastActivity = Date() }

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.checkProgress()
            }
        }
    }

    private func checkProgress() {
        let silence = Date().timeIntervalSince(lastActivity)
        switch phase {
        case .starting, .sending, .finishing:
            if silence > stallTimeout {
                lamp.otaWriteControl(OTARequest.abort)
                fail(OTALampError.timeout.message, retryHint: true)
            }
        case .rebooting:
            // Back after the reboot: wait for the version read, then report.
            if rebootDisconnectSeen, lamp.isConnected, lamp.firmwareVersion != nil {
                finish()
            } else if silence > rebootTimeout {
                fail("The lamp did not come back after the update. Unplug it, plug it back in and open the app again.")
            }
        default:
            watchdog?.cancel()
        }
    }

    private func setKeepAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
    }
}

// MARK: - LampOTADelegate

extension FirmwareUpdater: LampOTADelegate {
    func lamp(didReportOTAStatus status: OTAStatus) {
        handle(status)
    }

    func lamp(didFailOTAControlWrite error: Error) {
        switch phase {
        case .starting, .sending, .finishing:
            fail("The lamp did not accept the update request (\(error.localizedDescription)).", retryHint: true)
        default:
            break
        }
    }

    func lampIsReadyForOTAData() {
        pump()
    }

    func lampDidDisconnect() {
        switch phase {
        case .downloading:
            break  // checked again before sending
        case .starting, .sending, .finishing:
            fail(OTALampError.disconnected.message, retryHint: true)
        case .rebooting:
            touch()  // expected: the lamp restarts into the new firmware
            rebootDisconnectSeen = true
        default:
            break
        }
    }
}
