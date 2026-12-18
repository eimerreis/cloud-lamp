import CoreBluetooth
import Foundation

/// BLE OTA protocol shared with the firmware (`firmware/src/ota.h`).
/// Keep UUIDs, opcodes and codes in sync with the README "OTA protocol" tables.
enum FirmwareUUID {
    static let otaService = CBUUID(string: "5F4B0100-5D81-40A3-AF81-42B35BD4E614")
    static let otaControl = CBUUID(string: "5F4B0101-5D81-40A3-AF81-42B35BD4E614")
    static let otaData = CBUUID(string: "5F4B0102-5D81-40A3-AF81-42B35BD4E614")

    /// Standard Device Information Service and its Firmware Revision String.
    static let deviceInformation = CBUUID(string: "180A")
    static let firmwareRevision = CBUUID(string: "2A26")
}

enum OTARequest {
    /// `0x01`, image size (u32 LE), SHA-256 of the image (32 bytes).
    static func begin(size: Int, sha256: Data) -> Data {
        precondition(sha256.count == 32)
        return Data([0x01]) + LampCodec.uint32LE(UInt32(size)) + sha256
    }

    static let commit = Data([0x02])
    static let abort = Data([0x03])

    /// Data characteristic payload: sequence number (u16 LE) followed by image bytes.
    static func chunk(sequence: UInt16, payload: Data) -> Data {
        Data([UInt8(sequence & 0xFF), UInt8(sequence >> 8)]) + payload
    }

    static let chunkHeaderLength = 2
}

/// Status the lamp reports on the control characteristic (read and notify).
struct OTAStatus: Equatable {
    enum State: UInt8 {
        case idle = 0
        case receiving = 1
        case rebooting = 2
        case failed = 3
    }

    var state: State
    var error: OTALampError?
    var received: Int
    var total: Int
    /// Seconds left in the update window after power-on; 0 = closed.
    var windowRemaining: Int

    /// Layout: state, error, received (u32 LE), total (u32 LE), window seconds (u16 LE).
    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, let state = State(rawValue: bytes[0]) else { return nil }
        func u32(_ offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        self.state = state
        self.error = bytes[1] == 0 ? nil : OTALampError(rawValue: bytes[1]) ?? .unknown
        self.received = u32(2)
        self.total = u32(6)
        self.windowRemaining = Int(bytes[10]) | Int(bytes[11]) << 8
    }
}

/// Error codes reported by the lamp. Raw values are the on-wire codes.
enum OTALampError: UInt8, Equatable {
    case windowClosed = 1
    case busy = 2
    case invalidSize = 3
    case invalidRequest = 4
    case sequence = 5
    case flash = 6
    case incomplete = 7
    case checksum = 8
    case notStarted = 9
    case timeout = 10
    case disconnected = 11
    case aborted = 12
    case invalidImage = 13
    case unknown = 255

    var message: String {
        switch self {
        case .windowClosed:
            "The lamp only accepts updates for a few minutes after it is plugged in. Unplug the lamp, plug it back in, then tap Retry."
        case .busy: "Another phone is updating the lamp right now."
        case .invalidSize: "The firmware file does not fit on the lamp."
        case .invalidRequest: "The lamp did not understand the update request."
        case .sequence: "Some data got lost on the way to the lamp."
        case .flash: "The lamp could not store the new firmware."
        case .incomplete: "The lamp did not receive the whole firmware."
        case .checksum: "The firmware arrived damaged on the lamp."
        case .notStarted: "The lamp is not expecting an update right now."
        case .timeout: "The lamp stopped receiving data."
        case .disconnected: "The connection to the lamp was lost."
        case .aborted: "The update was cancelled."
        case .invalidImage: "This file is not lamp firmware."
        case .unknown: "The lamp reported an unknown error."
        }
    }
}
