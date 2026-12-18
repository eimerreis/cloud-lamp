# Cloud Lamp

A 3D-printed cloud night light: an ESP32-C3 Super Mini drives an addressable LED strip and is controlled over Bluetooth Low Energy from a small SwiftUI iPhone app.
No WiFi, no cloud, no hub.

```
firmware/   PlatformIO project (ESP32-C3, Arduino, FastLED, NimBLE)
ios/        Xcode project for the iOS app (SwiftUI, CoreBluetooth, iOS 17+)
enclosure/  Back plate generator for the ESP32-C3 holder and LED strip clips (see enclosure/README.md)
```

## Hardware

| Part | Notes |
| --- | --- |
| ESP32-C3 Super Mini | PlatformIO board `esp32-c3-devkitm-1` |
| WS2812B LED chain (GRB) | Data on GPIO 4, currently 6 LEDs |
| USB-C power | Default power budget 5 V / 500 mA |

## Firmware

### Configure

All hardware settings are build flags in `firmware/platformio.ini`, env `cloud_lamp`:

| Flag | Default | Meaning |
| --- | --- | --- |
| `NUM_LEDS` | `6` | Number of LEDs. Change this when you fit a longer strip. |
| `LED_DATA_PIN` | `4` | GPIO for the LED data line. |
| `MAX_MILLIAMPS` | `500` | FastLED power limiter budget. Raise it (e.g. 1500-2000) for a proper USB power supply and longer strips. |
| `LED_VOLTS` | `5` | Strip voltage for the power limiter. |

Fade times, frame rate and save debounce live in `firmware/include/config.h`.

### Build and flash

```sh
cd firmware
pio run                 # build
pio run -t upload       # build and flash over USB
pio device monitor      # serial log (115200 baud)
```

If `pio` is not on your `PATH`, use `~/.platformio/penv/bin/pio`.
If the upload cannot find or sync with the board, hold the **BOOT** button while plugging in the USB cable, then run the upload again.

The C3 Super Mini has no USB-UART bridge, so `Serial` goes through native USB-CDC (`ARDUINO_USB_MODE=1`, `ARDUINO_USB_CDC_ON_BOOT=1`); `monitor_rts = 0` / `monitor_dtr = 0` stop the monitor from resetting the board.
The USB serial device disappears and reappears on every reset, which is normal.

### Behavior

- Advertises as **Cloud Lamp** with the service UUID below, at a 20-40 ms interval for fast connects.
- Up to 3 simultaneous connections; advertising restarts after every connect and disconnect, so both phones can stay connected.
- Every change (from any phone, or from the sleep timer) is notified to all connected phones.
- Power and brightness changes fade smoothly; mode and color changes crossfade.
- Brightness is perceptual (roughly gamma 2), so low slider values stay usable as a night light.
- State is saved to NVS 2 s after the last change and restored on boot (the lamp fades in to the restored state).
- The sleep timer is not persisted; when it ends the lamp fades out over 15 s.

## BLE protocol

Service UUID: `5f4b0001-5d81-40a3-af81-42b35bd4e614`

All characteristics support **read, write and notify**.
Characteristics marked "no-rsp" also accept write-without-response (used by the app for sliders and color pickers).
Invalid writes are ignored and the real value is notified back.

| Characteristic | UUID | Bytes | Value |
| --- | --- | --- | --- |
| Power | `5f4b0002-5d81-40a3-af81-42b35bd4e614` | 1 | `0` off, `1` on. Switching off cancels the sleep timer. |
| Brightness (no-rsp) | `5f4b0003-5d81-40a3-af81-42b35bd4e614` | 1 | `0`-`255`, perceptual. |
| Mode | `5f4b0004-5d81-40a3-af81-42b35bd4e614` | 1 | `0` solid, `1` gradient, `2` breathe, `3` drift, `4` rainbow, `5` candle. |
| Colors (no-rsp) | `5f4b0005-5d81-40a3-af81-42b35bd4e614` | 6 | `R1 G1 B1 R2 G2 B2`: color A then color B. A 3-byte write sets only color A. |
| Speed (no-rsp) | `5f4b0006-5d81-40a3-af81-42b35bd4e614` | 1 | `1`-`255` effect speed (100 is the default). |
| Sleep timer | `5f4b0007-5d81-40a3-af81-42b35bd4e614` | 4 | uint32 little-endian seconds. Write: start timer (`0` cancels, max 12 h). Read/notify: seconds remaining. |

Modes:

| Id | Mode | Uses |
| --- | --- | --- |
| 0 | Solid | color A |
| 1 | Gradient | A to B across the strip |
| 2 | Breathe | color A, slow breathing (35-100 %), speed |
| 3 | Drift | A/B wave slowly sliding along the strip, speed |
| 4 | Rainbow | soft pastel hues drifting, speed |
| 5 | Candle | warm noise flicker based on color A, speed |

## iOS app

SwiftUI, CoreBluetooth, iOS 17+.
The project uses Xcode folder-synchronized groups, so new files under `ios/CloudLamp/` are picked up automatically.

What it does:

- On launch it reuses a lamp already connected to the phone, otherwise issues a pending connect to the remembered lamp and scans for the service UUID in parallel; the first lamp found is used if none is remembered.
- Reconnects automatically after a disconnect and re-syncs when the app comes back to the foreground.
- Shows the last known state instantly and replaces it with the lamp's values on connect.
- Slider and color picker writes are throttled to about 25 Hz (latest value wins) and use write-without-response.
- The toolbar menu has **Find another lamp** to forget the remembered lamp.

### Run on your iPhone (free Apple account)

1. Open `ios/CloudLamp.xcodeproj` in Xcode.
2. Select the **CloudLamp** target > **Signing & Capabilities**.
3. Pick your **Team** (your Apple ID "Personal Team"; add the account under Xcode > Settings > Accounts if needed).
4. Change the **Bundle Identifier** from `de.example.cloudlamp` to something unique, e.g. `de.<yourname>.cloudlamp`.
5. Connect the iPhone by cable, select it as run destination and press **Run**.
6. On the iPhone, enable **Settings > Privacy & Security > Developer Mode** if asked, and trust the developer profile under **Settings > General > VPN & Device Management**.
7. Allow Bluetooth when the app asks.

Repeat steps 5-7 for the second iPhone (it can use the same Apple ID team or its own).
Apps signed with a free account expire after 7 days: just run it from Xcode again.

Command-line build check (no signing):

```sh
cd ios
xcodebuild -project CloudLamp.xcodeproj -scheme CloudLamp \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The simulator has no Bluetooth, so the app stays in its disconnected state there.

## License

Code (firmware, iOS app, generator script) is MIT, see `LICENSE`.
The cloud lamp model itself is not part of this repo; see `enclosure/README.md`.
