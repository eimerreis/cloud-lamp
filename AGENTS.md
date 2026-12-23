# AGENTS.md

Cloud Lamp: ESP32-C3 firmware (`firmware/`, PlatformIO) and a SwiftUI iOS app (`ios/`). The README is the reference for hardware, BLE protocol, OTA and the app.

## Flashing a lamp over USB

```sh
firmware/scripts/flash.sh                # latest release, 6 LEDs
firmware/scripts/flash.sh --leds 5       # strip with 5 LEDs
firmware/scripts/flash.sh --erase        # brand-new board (wipes saved state)
```

Builds the release in a temporary worktree, flashes the only `/dev/cu.usbmodem*` device and prints the boot log with the lamp's name and serial. Claude Code: skill `flash-esp-firmware`.

## Builds

- Firmware: `cd firmware && pio run` (PlatformIO, `~/.platformio/penv/bin/pio` if not on PATH).
- iOS (simulator, unsigned): `cd ios && xcodebuild -project CloudLamp.xcodeproj -scheme CloudLamp -destination 'generic/platform=iOS Simulator' build`.
- New files under `ios/CloudLamp/` are picked up automatically (folder-synchronized group).

## Rules

- BLE UUIDs, characteristic formats and mode numbers are protocol: keep firmware, app and README in sync.
- Never change the partition table or move NVS (lamps in the field only get app images over OTA).
- Don't publish the MakerWorld-derived 3D meshes (license).
