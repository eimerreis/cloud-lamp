import SwiftUI

struct ContentView: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(FirmwareUpdater.self) private var firmware
    @State private var showFirmware = DemoLamp.opensFirmware
    @State private var showLampPicker = false
    @State private var showSmartHome = DemoLamp.opensSmartHome
    private static let sleepTimerSection = "sleepTimer"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        PowerHeader()
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }

                    Section("Brightness") {
                        BrightnessRow()
                    }

                    Section("Mode") {
                        ModeGrid()
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    }

                    ColorSection()

                    if lamp.state.mode.isAnimated {
                        Section("Speed") {
                            SpeedRow()
                        }
                    }

                    Section {
                        SleepTimerRow()
                    } header: {
                        Text("Sleep timer")
                    } footer: {
                        Text("Fades out gently when the timer ends.")
                    }
                    .id(Self.sleepTimerSection)
                }
                .onAppear {
                    if DemoLamp.scrollsToBottom { proxy.scrollTo(Self.sleepTimerSection, anchor: .bottom) }
                }
            }
            .disabled(!lamp.isConnected)
            .animation(.default, value: lamp.state.mode)
            .navigationTitle(lamp.lampName ?? "Cloud Lamp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionBadge()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Firmware", systemImage: "arrow.down.circle") {
                            showFirmware = true
                        }
                        Button("Smart Home", systemImage: "house") {
                            showSmartHome = true
                        }
                        Button("Choose lamp", systemImage: "list.bullet") {
                            showLampPicker = true
                        }
                        .disabled(firmware.phase.isBusy)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showFirmware) {
                FirmwareView()
            }
            .sheet(isPresented: $showLampPicker) {
                LampPickerView()
            }
            .sheet(isPresented: $showSmartHome) {
                SmartHomeView()
            }
        }
    }
}

// MARK: - Connection badge

struct ConnectionBadge: View {
    @Environment(LampConnection.self) private var lamp

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            if !lamp.isConnected {
                Text(lamp.status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.easeInOut, value: lamp.status)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(lamp.status.label)
    }

    private var dotColor: Color {
        switch lamp.status {
        case .connected: .green
        case .connecting, .searching, .starting: .orange
        case .bluetoothOff, .unauthorized, .unsupported: .red
        }
    }
}

// MARK: - Power

struct PowerHeader: View {
    @Environment(LampConnection.self) private var lamp
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = lamp.state
        VStack(spacing: 12) {
            Button {
                lamp.setPower(!state.power)
            } label: {
                ZStack {
                    Circle()
                        .fill(state.power ? AnyShapeStyle(glow) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)))
                        .frame(width: 168, height: 168)
                        .shadow(color: state.power ? state.colorA.color.opacity(0.45) : .clear, radius: 28)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 76))
                        .foregroundStyle(state.power ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                        .shadow(color: .black.opacity(state.power ? 0.15 : 0), radius: 6, y: 2)
                    if state.power {
                        SleepyZs()
                            .transition(.opacity)
                    }
                }
                .contentShape(Circle())
                .keyframeAnimator(initialValue: 0.0, trigger: lamp.offNudge) { content, offset in
                    content.offset(x: reduceMotion ? 0 : offset)
                } keyframes: { _ in
                    KeyframeTrack {
                        LinearKeyframe(-12, duration: 0.06)
                        LinearKeyframe(10, duration: 0.08)
                        LinearKeyframe(-7, duration: 0.08)
                        LinearKeyframe(4, duration: 0.07)
                        SpringKeyframe(0, duration: 0.2)
                    }
                }
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .medium), trigger: state.power)
            .sensoryFeedback(.warning, trigger: lamp.offNudge)
            .accessibilityLabel("Power")
            .accessibilityValue(state.power ? "On" : "Off")
            .accessibilityHint(state.power ? "" : "Turns the lamp on")

            VStack(spacing: 2) {
                Text(state.power ? "On · \(percent(state.brightness))" : "Off")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                if !state.power {
                    Text("Tap the cloud to turn it on")
                        .font(.subheadline)
                        .foregroundStyle(lamp.offNudge > 0 ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)  // the button already announces on/off
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .animation(.easeInOut(duration: 0.35), value: state.power)
        .animation(.easeInOut(duration: 0.25), value: lamp.offNudge)
    }

    /// Approximates what the lamp shows for the current mode.
    private var glow: some ShapeStyle {
        let state = lamp.state
        let opacity = 0.45 + 0.55 * Double(state.brightness) / 255
        let colors: [Color] = switch state.mode {
        case .gradient, .drift: [state.colorA.color, state.colorB.color]
        case .rainbow: [.pink, .orange, .yellow, .mint, .cyan, .purple]
        case .solid, .breathe, .candle: [state.colorA.color, state.colorA.color]
        }
        return LinearGradient(colors: colors.map { $0.opacity(opacity) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Little "z"s drifting up from the cloud while the night light is on.
struct SleepyZs: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let period: Double = 4
    private let count = 3

    var body: some View {
        Group {
            if reduceMotion {
                Text("z")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .offset(x: 34, y: -36)
                    .opacity(0.8)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<count, id: \.self) { index in
                            let progress = (time / period + Double(index) / Double(count))
                                .truncatingRemainder(dividingBy: 1)
                            Text("z")
                                .font(.system(size: 13 + 15 * progress, weight: .heavy, design: .rounded))
                                .rotationEffect(.degrees(-14))
                                .opacity(sin(progress * .pi))
                                .offset(
                                    x: 28 + 34 * progress + 4 * sin(progress * 3 * .pi),
                                    y: -22 - 50 * progress
                                )
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

func percent(_ value: UInt8) -> String {
    "\(Int((Double(value) / 255 * 100).rounded()))%"
}

// MARK: - Brightness

struct BrightnessRow: View {
    @Environment(LampConnection.self) private var lamp

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { Double(lamp.state.brightness) },
                    set: { lamp.setBrightness(UInt8($0.rounded())) }
                ),
                in: 1...255
            )
            .accessibilityLabel("Brightness")
            .accessibilityValue(percent(lamp.state.brightness))
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Mode

struct ModeGrid: View {
    @Environment(LampConnection.self) private var lamp

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(LampMode.allCases) { mode in
                let selected = lamp.state.mode == mode
                Button {
                    lamp.setMode(mode)
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.symbol)
                            .font(.title3)
                            .frame(height: 24)
                        Text(mode.title)
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: lamp.state.mode)
    }
}

// MARK: - Colors

struct ColorSection: View {
    @Environment(LampConnection.self) private var lamp

    var body: some View {
        let labels = lamp.state.mode.colorLabels
        if !labels.isEmpty {
            Section("Colors") {
                ColorPicker(labels[0], selection: Binding(
                    get: { lamp.state.colorA.color },
                    set: { lamp.setColorA(RGB($0)) }
                ), supportsOpacity: false)

                if labels.count > 1 {
                    ColorPicker(labels[1], selection: Binding(
                        get: { lamp.state.colorB.color },
                        set: { lamp.setColorB(RGB($0)) }
                    ), supportsOpacity: false)
                }

                PresetRow()
            }
        }
    }
}

/// Quick night-light friendly presets for color A.
struct PresetRow: View {
    @Environment(LampConnection.self) private var lamp

    private let presets: [(String, RGB)] = [
        ("Candle", RGB(r: 255, g: 120, b: 30)),
        ("Warm", RGB(r: 255, g: 160, b: 80)),
        ("Rose", RGB(r: 255, g: 90, b: 120)),
        ("Lavender", RGB(r: 150, g: 110, b: 255)),
        ("Ocean", RGB(r: 40, g: 120, b: 255)),
        ("Mint", RGB(r: 60, g: 230, b: 160)),
    ]

    var body: some View {
        HStack {
            ForEach(presets, id: \.0) { name, rgb in
                Button {
                    lamp.setColorA(rgb)
                } label: {
                    Circle()
                        .fill(rgb.color)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(.primary.opacity(lamp.state.colorA == rgb ? 0.8 : 0.1), lineWidth: 2))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Speed

struct SpeedRow: View {
    @Environment(LampConnection.self) private var lamp

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tortoise")
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { Double(lamp.state.speed) },
                    set: { lamp.setSpeed(UInt8($0.rounded())) }
                ),
                in: 10...255
            )
            .accessibilityLabel("Effect speed")
            Image(systemName: "hare")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Sleep timer

struct SleepTimerRow: View {
    @Environment(LampConnection.self) private var lamp

    private let options = [15, 30, 45, 60, 90, 120]

    var body: some View {
        HStack {
            Label("Turn off", systemImage: "moon.zzz")
            Spacer()
            if let end = lamp.state.sleepEnd, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .destructive) {
                    lamp.setSleepTimer(minutes: 0)
                }
                .buttonStyle(.borderless)
                .padding(.leading, 8)
            } else {
                Menu {
                    ForEach(options, id: \.self) { minutes in
                        Button(label(minutes)) { lamp.setSleepTimer(minutes: minutes) }
                    }
                } label: {
                    Text("Off")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func label(_ minutes: Int) -> String {
        minutes < 60 ? "In \(minutes) min" : minutes % 60 == 0 ? "In \(minutes / 60) h" : "In \(minutes / 60) h \(minutes % 60) min"
    }
}

#Preview {
    let lamp = LampConnection()
    ContentView()
        .environment(lamp)
        .environment(FirmwareUpdater(lamp: lamp))
}
