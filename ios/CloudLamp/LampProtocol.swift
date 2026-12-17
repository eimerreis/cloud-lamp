import CoreBluetooth
import SwiftUI

/// BLE protocol shared with the firmware (`firmware/src/ble_service.h`).
/// Keep UUIDs and value layouts in sync with the README protocol table.
enum LampUUID {
    static let service = CBUUID(string: "5F4B0001-5D81-40A3-AF81-42B35BD4E614")
    static let power = CBUUID(string: "5F4B0002-5D81-40A3-AF81-42B35BD4E614")
    static let brightness = CBUUID(string: "5F4B0003-5D81-40A3-AF81-42B35BD4E614")
    static let mode = CBUUID(string: "5F4B0004-5D81-40A3-AF81-42B35BD4E614")
    static let colors = CBUUID(string: "5F4B0005-5D81-40A3-AF81-42B35BD4E614")
    static let speed = CBUUID(string: "5F4B0006-5D81-40A3-AF81-42B35BD4E614")
    static let sleep = CBUUID(string: "5F4B0007-5D81-40A3-AF81-42B35BD4E614")

    static let allCharacteristics = [power, brightness, mode, colors, speed, sleep]
}

/// Lamp modes. Raw values are the on-wire mode ids.
enum LampMode: UInt8, CaseIterable, Identifiable, Codable {
    case solid = 0
    case gradient = 1
    case breathe = 2
    case drift = 3
    case rainbow = 4
    case candle = 5

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .solid: "Solid"
        case .gradient: "Gradient"
        case .breathe: "Breathe"
        case .drift: "Drift"
        case .rainbow: "Rainbow"
        case .candle: "Candle"
        }
    }

    var symbol: String {
        switch self {
        case .solid: "circle.fill"
        case .gradient: "circle.lefthalf.filled"
        case .breathe: "lungs.fill"
        case .drift: "water.waves"
        case .rainbow: "rainbow"
        case .candle: "flame.fill"
        }
    }

    /// Labels for the color pickers this mode uses (empty = no colors).
    var colorLabels: [String] {
        switch self {
        case .solid, .breathe: ["Color"]
        case .gradient, .drift: ["Start", "End"]
        case .candle: ["Flame"]
        case .rainbow: []
        }
    }

    var isAnimated: Bool {
        switch self {
        case .solid, .gradient: false
        case .breathe, .drift, .rainbow, .candle: true
        }
    }
}

/// 8-bit sRGB color as sent to the lamp.
struct RGB: Equatable, Codable {
    var r: UInt8
    var g: UInt8
    var b: UInt8

    init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        self.init(r: byte(red), g: byte(green), b: byte(blue))
    }

    var color: Color {
        Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}

/// Mirror of the lamp state as shown in the UI.
struct LampState: Equatable, Codable {
    var power = true
    var brightness: UInt8 = 120
    var mode: LampMode = .solid
    var colorA = RGB(r: 255, g: 140, b: 60)
    var colorB = RGB(r: 110, g: 80, b: 255)
    var speed: UInt8 = 100
    /// When the sleep timer switches the lamp off; nil = no timer.
    var sleepEnd: Date?
}

// MARK: - Encoding

enum LampCodec {
    static func colors(_ a: RGB, _ b: RGB) -> Data { Data([a.r, a.g, a.b, b.r, b.g, b.b]) }

    static func uint32LE(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    static func decodeUInt32LE(_ data: Data) -> UInt32? {
        guard data.count == 4 else { return nil }
        return data.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }
}
