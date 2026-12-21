import CoreBluetooth
import Foundation
import Observation

/// Owns the CoreBluetooth connection to the lamp and mirrors its state.
///
/// Connection strategy (fast path first):
/// 1. A lamp already connected at system level is reused immediately.
/// 2. The remembered lamp gets a pending `connect`, which iOS completes as soon
///    as the lamp advertises (no timeout).
/// 3. In parallel we scan for the service UUID; the first lamp found is used
///    when nothing is remembered, or when the remembered one stays silent.
///
/// Writes are throttled per characteristic (latest value wins, ~25 Hz) and
/// notifications that echo our own recent writes are ignored so sliders don't
/// jump back while dragging.
///
/// With several lamps around, the lamp picker calls `startBrowsing()` to list
/// every lamp in range and `select(_:)` to switch; the choice is remembered.
@MainActor
@Observable
final class LampConnection: NSObject {
    enum Status: Equatable {
        case starting
        case bluetoothOff
        case unauthorized
        case unsupported
        case searching
        case connecting
        case connected

        var label: String {
            switch self {
            case .starting: "Starting"
            case .bluetoothOff: "Bluetooth is off"
            case .unauthorized: "Bluetooth access denied"
            case .unsupported: "Bluetooth unavailable"
            case .searching: "Searching"
            case .connecting: "Connecting"
            case .connected: "Connected"
            }
        }
    }

    private(set) var status: Status = .starting
    private(set) var state: LampState = LampConnection.loadCachedState()
    private(set) var lampName: String?
    /// The lamp being controlled (connected or connecting).
    private(set) var currentLampID: UUID?
    /// Lamps in range while the picker is open, sorted by name.
    private(set) var nearbyLamps: [NearbyLamp] = []
    /// Firmware Revision String from the Device Information Service; nil until read
    /// (or on firmware older than BLE OTA support).
    private(set) var firmwareVersion: String?
    /// Whether the connected lamp offers the BLE OTA service; nil until discovered.
    private(set) var supportsFirmwareUpdate: Bool?
    /// Last status the lamp reported on the OTA control characteristic.
    private(set) var otaStatus: OTAStatus?
    private(set) var otaStatusReceivedAt: Date?
    /// Whether the connected lamp offers Wi-Fi/MQTT settings (firmware 0.3.0+); nil until discovered.
    private(set) var supportsConnectivity: Bool?
    private(set) var connectivity: ConnectivityStatus?

    var isConnected: Bool { status == .connected }

    /// Bumped when a setting changes while the lamp is off, so the UI can point at the power button.
    private(set) var offNudge = 0
    @ObservationIgnored private var lastOffNudge = Date.distantPast

    /// Receives OTA events; set by `FirmwareUpdater`.
    @ObservationIgnored weak var otaDelegate: LampOTADelegate?

    // MARK: Private state

    @ObservationIgnored private var central: CBCentralManager!
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var characteristics: [CBUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var otaControl: CBCharacteristic?
    @ObservationIgnored private var otaData: CBCharacteristic?
    @ObservationIgnored private var connectivityConfig: CBCharacteristic?
    @ObservationIgnored private var connectivityStatus: CBCharacteristic?
    @ObservationIgnored private var scanStartedAt: Date?
    /// Last advertisement from the remembered lamp. While it keeps advertising it is
    /// in range, so a slow connect must not hand the phone to another lamp.
    @ObservationIgnored private var rememberedLastSeen: Date?
    @ObservationIgnored private var isBrowsing = false
    @ObservationIgnored private var knownPeripherals: [UUID: CBPeripheral] = [:]
    /// Names from advertisements; iOS caches `CBPeripheral.name` and can show a stale one.
    @ObservationIgnored private var advertisedNames: [UUID: String] = [:]

    @ObservationIgnored private var pendingWrites: [CBUUID: Data] = [:]
    @ObservationIgnored private var lastSent: [CBUUID: Date] = [:]
    @ObservationIgnored private var lastLocalWrite: [CBUUID: Date] = [:]
    @ObservationIgnored private var scheduledFlushes: [CBUUID: Task<Void, Never>] = [:]

    private let writeInterval: TimeInterval = 1.0 / 25.0
    private let echoSuppression: TimeInterval = 0.6
    /// How long to wait for the remembered lamp before taking another one.
    /// How long the remembered lamp may stay silent before another one is taken.
    private let rememberedLampGrace: TimeInterval = 5

    private static let servicesToDiscover = [
        LampUUID.service, FirmwareUUID.otaService, FirmwareUUID.deviceInformation, ConnectivityUUID.service,
    ]

    private static let rememberedIDKey = "rememberedLampID"
    private static let cachedStateKey = "cachedLampState"

    private var rememberedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.rememberedIDKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.rememberedIDKey) }
    }

    /// Screenshot mode (Debug builds only): a fake connected lamp, no Bluetooth.
    @ObservationIgnored private let demo = DemoLamp.fromLaunchArguments()

    override init() {
        super.init()
        if let demo {
            status = .connected
            state = demo.state
            lampName = demo.name
            firmwareVersion = demo.firmwareVersion
            supportsFirmwareUpdate = true
            supportsConnectivity = true
            connectivity = demo.connectivity
            return
        }
        central = CBCentralManager(delegate: self, queue: nil)
    }

    /// The last known state, shown instantly; the lamp's values replace it on connect.
    private static func loadCachedState() -> LampState {
        guard let data = UserDefaults.standard.data(forKey: cachedStateKey),
              var cached = try? JSONDecoder().decode(LampState.self, from: data) else {
            return LampState()
        }
        cached.sleepEnd = nil
        return cached
    }

    // MARK: - Public API

    /// Call on launch and whenever the app becomes active.
    func ensureConnected() {
        guard demo == nil, central.state == .poweredOn else { return }

        if let peripheral {
            switch peripheral.state {
            case .connected:
                if characteristics.isEmpty {
                    peripheral.discoverServices(Self.servicesToDiscover)
                } else {
                    refreshAll()  // catch up on changes made while we were suspended
                }
                return
            case .connecting:
                startScan()
                return
            default:
                break
            }
        }

        let alreadyConnected = central.retrieveConnectedPeripherals(withServices: [LampUUID.service])
        if let match = alreadyConnected.first(where: { $0.identifier == rememberedID }) ?? alreadyConnected.first {
            connect(match)
            return
        }

        if let id = rememberedID, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known)
        }
        startScan()
    }

    /// Starts listing nearby lamps in `nearbyLamps`; pair with `stopBrowsing()`.
    func startBrowsing() {
        guard demo == nil else { return }
        isBrowsing = true
        nearbyLamps = []
        if let peripheral {
            recordNearby(peripheral, name: nil, rssi: nil)
        }
        // Lamps connected at system level (e.g. by another app session) may not be advertising.
        if central.state == .poweredOn {
            for connected in central.retrieveConnectedPeripherals(withServices: [LampUUID.service]) {
                recordNearby(connected, name: nil, rssi: nil)
            }
        }
        startScan()
    }

    func stopBrowsing() {
        guard isBrowsing else { return }
        isBrowsing = false
        if peripheral?.state == .connected { stopScan() }
    }

    /// Switches to the given lamp and remembers it for next launch.
    func select(_ id: UUID) {
        guard demo == nil, let target = knownPeripherals[id] else { return }
        rememberedID = id
        rememberedLastSeen = Date()  // it is in the list, so it was just heard
        guard peripheral?.identifier != id else { return }
        lampName = advertisedNames[id] ?? target.name
        connect(target)
    }

    /// Lamp name for lists; adds a short ID when two lamps share a name
    /// (firmware before per-lamp names advertises plain "Cloud Lamp").
    func displayName(for lamp: NearbyLamp) -> String {
        let duplicates = nearbyLamps.filter { $0.name == lamp.name }.count
        guard duplicates > 1 else { return lamp.name }
        return "\(lamp.name) (\(lamp.id.uuidString.prefix(4)))"
    }

    /// Sends Wi-Fi/MQTT settings; the lamp applies them right away and reports via `connectivity`.
    func configureConnectivity(_ config: ConnectivityConfig) {
        guard demo == nil, let peripheral, let connectivityConfig,
              let data = try? JSONEncoder().encode(config) else { return }
        peripheral.writeValue(data, for: connectivityConfig, type: .withResponse)
    }

    func persistCache() {
        guard demo == nil else { return }
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.cachedStateKey)
        }
    }

    func setPower(_ on: Bool) {
        state.power = on
        if !on { state.sleepEnd = nil }  // the lamp cancels its timer on manual off
        send(Data([on ? 1 : 0]), to: LampUUID.power)
    }

    func setBrightness(_ value: UInt8) {
        nudgeIfOff()
        state.brightness = value
        send(Data([value]), to: LampUUID.brightness)
    }

    func setMode(_ mode: LampMode) {
        nudgeIfOff()
        state.mode = mode
        send(Data([mode.rawValue]), to: LampUUID.mode)
    }

    func setColorA(_ color: RGB) {
        nudgeIfOff()
        state.colorA = color
        send(LampCodec.colors(state.colorA, state.colorB), to: LampUUID.colors)
    }

    func setColorB(_ color: RGB) {
        nudgeIfOff()
        state.colorB = color
        send(LampCodec.colors(state.colorA, state.colorB), to: LampUUID.colors)
    }

    func setSpeed(_ value: UInt8) {
        nudgeIfOff()
        state.speed = max(1, value)
        send(Data([state.speed]), to: LampUUID.speed)
    }

    /// 0 cancels the sleep timer.
    /// At most once per second, so dragging a slider gives one nudge, not dozens.
    private func nudgeIfOff() {
        guard !state.power, Date().timeIntervalSince(lastOffNudge) > 1 else { return }
        lastOffNudge = Date()
        offNudge += 1
    }

    func setSleepTimer(minutes: Int) {
        let seconds = UInt32(max(0, minutes) * 60)
        state.sleepEnd = seconds > 0 ? Date().addingTimeInterval(TimeInterval(seconds)) : nil
        send(LampCodec.uint32LE(seconds), to: LampUUID.sleep)
    }

    // MARK: - Connection helpers

    private func startScan() {
        guard central.state == .poweredOn, !central.isScanning else { return }
        scanStartedAt = Date()
        if peripheral == nil { status = .searching }
        // Duplicates let us re-evaluate a non-remembered lamp after the grace period.
        central.scanForPeripherals(
            withServices: [LampUUID.service],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    private func stopScan() {
        guard !isBrowsing else { return }  // the picker keeps scanning while open
        if central.isScanning { central.stopScan() }
        scanStartedAt = nil
    }

    private func connect(_ target: CBPeripheral) {
        if let current = peripheral, current.identifier != target.identifier {
            central.cancelPeripheralConnection(current)
            resetConnectionState()
        }
        peripheral = target
        currentLampID = target.identifier
        knownPeripherals[target.identifier] = target
        target.delegate = self
        lampName = advertisedNames[target.identifier] ?? target.name ?? lampName

        if target.state == .connected {
            stopScan()
            status = .connecting
            target.discoverServices(Self.servicesToDiscover)
        } else if target.state != .connecting {
            status = .connecting
            central.connect(target, options: nil)
        }
    }

    private func resetConnectionState() {
        characteristics = [:]
        otaControl = nil
        otaData = nil
        firmwareVersion = nil
        supportsFirmwareUpdate = nil
        supportsConnectivity = nil
        connectivity = nil
        connectivityConfig = nil
        connectivityStatus = nil
        otaStatus = nil
        otaStatusReceivedAt = nil
        pendingWrites = [:]
        scheduledFlushes.values.forEach { $0.cancel() }
        scheduledFlushes = [:]
    }

    private func refreshAll() {
        guard let peripheral else { return }
        characteristics.values.forEach { peripheral.readValue(for: $0) }
    }

    // MARK: - Writes

    private func send(_ data: Data, to uuid: CBUUID) {
        lastLocalWrite[uuid] = Date()
        pendingWrites[uuid] = data
        flush(uuid)
    }

    private func flush(_ uuid: CBUUID) {
        guard let data = pendingWrites[uuid],
              let peripheral, peripheral.state == .connected,
              let characteristic = characteristics[uuid] else { return }

        let elapsed = Date().timeIntervalSince(lastSent[uuid] ?? .distantPast)
        if elapsed < writeInterval {
            guard scheduledFlushes[uuid] == nil else { return }
            let delay = writeInterval - elapsed
            scheduledFlushes[uuid] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.scheduledFlushes[uuid] = nil
                self.flush(uuid)
            }
            return
        }

        let withoutResponse = characteristic.properties.contains(.writeWithoutResponse)
        if withoutResponse && !peripheral.canSendWriteWithoutResponse {
            return  // retried from peripheralIsReady(toSendWriteWithoutResponse:)
        }
        peripheral.writeValue(data, for: characteristic, type: withoutResponse ? .withoutResponse : .withResponse)
        pendingWrites[uuid] = nil
        lastSent[uuid] = Date()
        lastLocalWrite[uuid] = Date()
    }

    // MARK: - Firmware update (OTA)

    /// Largest data characteristic write (header + payload); nil when not connected.
    var otaMaxWriteLength: Int? {
        guard let peripheral, peripheral.state == .connected, otaData != nil else { return nil }
        return min(peripheral.maximumWriteValueLength(for: .withoutResponse), 512)
    }

    var otaCanSendData: Bool {
        guard let peripheral, peripheral.state == .connected, otaData != nil else { return false }
        return peripheral.canSendWriteWithoutResponse
    }

    /// Writes a control request (with response). Returns false when not connected.
    @discardableResult
    func otaWriteControl(_ data: Data) -> Bool {
        guard let peripheral, peripheral.state == .connected, let otaControl else { return false }
        peripheral.writeValue(data, for: otaControl, type: .withResponse)
        return true
    }

    /// Queues a data chunk without response. Only call while `otaCanSendData` is true;
    /// `lampIsReadyForOTAData()` signals when more can be sent.
    @discardableResult
    func otaWriteData(_ data: Data) -> Bool {
        guard let peripheral, peripheral.state == .connected, let otaData,
              peripheral.canSendWriteWithoutResponse else { return false }
        peripheral.writeValue(data, for: otaData, type: .withoutResponse)
        return true
    }

    /// Re-reads the OTA status (e.g. to refresh the update window countdown).
    func refreshOTAStatus() {
        guard let peripheral, peripheral.state == .connected, let otaControl else { return }
        peripheral.readValue(for: otaControl)
    }

    // MARK: - Incoming values

    private func apply(_ data: Data, from uuid: CBUUID) {
        if let last = lastLocalWrite[uuid], Date().timeIntervalSince(last) < echoSuppression {
            return  // our own write echoing back; local value is newer
        }
        switch uuid {
        case LampUUID.power where data.count == 1:
            state.power = data[0] == 1
        case LampUUID.brightness where data.count == 1:
            state.brightness = data[0]
        case LampUUID.mode where data.count == 1:
            if let mode = LampMode(rawValue: data[0]) { state.mode = mode }
        case LampUUID.colors where data.count == 6:
            state.colorA = RGB(r: data[0], g: data[1], b: data[2])
            state.colorB = RGB(r: data[3], g: data[4], b: data[5])
        case LampUUID.speed where data.count == 1:
            state.speed = data[0]
        case LampUUID.sleep:
            if let seconds = LampCodec.decodeUInt32LE(data) {
                state.sleepEnd = seconds > 0 ? Date().addingTimeInterval(TimeInterval(seconds)) : nil
            }
        default:
            break
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension LampConnection: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                status = peripheral == nil ? .searching : .connecting
                ensureConnected()
            case .poweredOff:
                resetConnectionState()
                scanStartedAt = nil
                status = .bluetoothOff
            case .unauthorized:
                status = .unauthorized
            case .unsupported:
                status = .unsupported
            default:
                status = .starting
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover discovered: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        MainActor.assumeIsolated {
            let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            if let name { advertisedNames[discovered.identifier] = name }
            knownPeripherals[discovered.identifier] = discovered
            let isRemembered = discovered.identifier == rememberedID
            if isRemembered { rememberedLastSeen = Date() }
            if isBrowsing { recordNearby(discovered, name: name, rssi: RSSI.intValue) }

            if let current = peripheral, current.state == .connected { return }
            if peripheral?.identifier == discovered.identifier, discovered.state == .connecting { return }

            let remembered = rememberedID != nil
            let waitingSince = max(scanStartedAt ?? .distantPast, rememberedLastSeen ?? .distantPast)
            let graceOver = Date().timeIntervalSince(waitingSince) > rememberedLampGrace
            guard isRemembered || !remembered || graceOver else { return }

            connect(discovered)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        MainActor.assumeIsolated {
            guard connected === peripheral else { return }
            stopScan()
            rememberedID = connected.identifier
            lampName = advertisedNames[connected.identifier] ?? connected.name ?? lampName
            connected.discoverServices(Self.servicesToDiscover)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect failed: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated { handleDisconnect(of: failed) }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral disconnected: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated { handleDisconnect(of: disconnected) }
    }

    /// Adds or refreshes a picker entry. Lamps advertise every few dozen ms, so
    /// RSSI-only updates are throttled to keep the list from re-rendering constantly.
    private func recordNearby(_ found: CBPeripheral, name: String?, rssi: Int?) {
        knownPeripherals[found.identifier] = found
        let resolvedName = name ?? advertisedNames[found.identifier] ?? found.name ?? "Cloud Lamp"
        let validRSSI = rssi.flatMap { $0 == 127 ? nil : $0 }  // 127 = not available
        let now = Date()

        if let index = nearbyLamps.firstIndex(where: { $0.id == found.identifier }) {
            var entry = nearbyLamps[index]
            let renamed = entry.name != resolvedName
            guard renamed || now.timeIntervalSince(entry.updatedAt) > 1 else { return }
            entry.name = resolvedName
            entry.rssi = validRSSI ?? entry.rssi
            entry.updatedAt = now
            nearbyLamps[index] = entry
            if renamed { sortNearby() }
        } else {
            nearbyLamps.append(NearbyLamp(id: found.identifier, name: resolvedName, rssi: validRSSI, updatedAt: now))
            sortNearby()
        }
    }

    private func sortNearby() {
        nearbyLamps.sort { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }

    private func handleDisconnect(of lost: CBPeripheral) {
        guard lost === peripheral else { return }
        resetConnectionState()
        otaDelegate?.lampDidDisconnect()
        guard central.state == .poweredOn else { return }
        // Pending connect: iOS reconnects as soon as the lamp is back in range.
        status = .connecting
        central.connect(lost, options: nil)
        startScan()
    }
}

// MARK: - CBPeripheralDelegate

extension LampConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            let services = peripheral.services ?? []
            if error == nil {
                supportsFirmwareUpdate = services.contains { $0.uuid == FirmwareUUID.otaService }
                supportsConnectivity = services.contains { $0.uuid == ConnectivityUUID.service }
            }
            for service in services {
                switch service.uuid {
                case LampUUID.service:
                    peripheral.discoverCharacteristics(LampUUID.allCharacteristics, for: service)
                case FirmwareUUID.otaService:
                    peripheral.discoverCharacteristics([FirmwareUUID.otaControl, FirmwareUUID.otaData], for: service)
                case FirmwareUUID.deviceInformation:
                    peripheral.discoverCharacteristics([FirmwareUUID.firmwareRevision], for: service)
                case ConnectivityUUID.service:
                    peripheral.discoverCharacteristics([ConnectivityUUID.config, ConnectivityUUID.status], for: service)
                default:
                    break
                }
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            switch service.uuid {
            case LampUUID.service:
                for characteristic in service.characteristics ?? [] {
                    characteristics[characteristic.uuid] = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    peripheral.readValue(for: characteristic)
                }
                status = .connected
            case FirmwareUUID.otaService:
                for characteristic in service.characteristics ?? [] {
                    switch characteristic.uuid {
                    case FirmwareUUID.otaControl:
                        otaControl = characteristic
                        peripheral.setNotifyValue(true, for: characteristic)
                        peripheral.readValue(for: characteristic)
                    case FirmwareUUID.otaData:
                        otaData = characteristic
                    default:
                        break
                    }
                }
            case FirmwareUUID.deviceInformation:
                for characteristic in service.characteristics ?? [] where characteristic.uuid == FirmwareUUID.firmwareRevision {
                    peripheral.readValue(for: characteristic)
                }
            case ConnectivityUUID.service:
                for characteristic in service.characteristics ?? [] {
                    switch characteristic.uuid {
                    case ConnectivityUUID.config:
                        connectivityConfig = characteristic
                    case ConnectivityUUID.status:
                        connectivityStatus = characteristic
                        peripheral.setNotifyValue(true, for: characteristic)
                        peripheral.readValue(for: characteristic)
                    default:
                        break
                    }
                }
            default:
                break
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard error == nil, let data = characteristic.value else { return }
            switch characteristic.uuid {
            case FirmwareUUID.firmwareRevision:
                firmwareVersion = String(decoding: data, as: UTF8.self)
            case ConnectivityUUID.status:
                if let decoded = try? JSONDecoder().decode(ConnectivityStatus.self, from: data) {
                    connectivity = decoded
                } else if let status = connectivityStatus,
                          data.count >= peripheral.maximumWriteValueLength(for: .withoutResponse) {
                    // A full-size notification was cut off at the MTU; read the whole value.
                    peripheral.readValue(for: status)
                }
            case FirmwareUUID.otaControl:
                guard let status = OTAStatus(data) else { return }
                otaStatus = status
                otaStatusReceivedAt = Date()
                otaDelegate?.lamp(didReportOTAStatus: status)
            default:
                apply(data, from: characteristic.uuid)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            guard characteristic.uuid == FirmwareUUID.otaControl, let error else { return }
            otaDelegate?.lamp(didFailOTAControlWrite: error)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            for uuid in pendingWrites.keys { flush(uuid) }
            otaDelegate?.lampIsReadyForOTAData()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        MainActor.assumeIsolated {
            characteristics = [:]
            otaControl = nil
            otaData = nil
            connectivityConfig = nil
            connectivityStatus = nil
            peripheral.discoverServices(Self.servicesToDiscover)
        }
    }
}

// MARK: - OTA delegate

/// Events the firmware updater needs from the BLE connection.
@MainActor
protocol LampOTADelegate: AnyObject {
    func lamp(didReportOTAStatus status: OTAStatus)
    func lamp(didFailOTAControlWrite error: Error)
    func lampIsReadyForOTAData()
    func lampDidDisconnect()
}

/// A lamp seen while browsing.
struct NearbyLamp: Identifiable, Equatable {
    let id: UUID
    var name: String
    /// Signal strength in dBm; nil for lamps found without an advertisement.
    var rssi: Int?
    var updatedAt: Date
}
