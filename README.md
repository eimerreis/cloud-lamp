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
| `OTA_WINDOW_SECONDS` | `180` | Seconds after power-on during which a firmware update may start. |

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

### Version and partitions

The firmware version comes from the `CLOUD_LAMP_VERSION` environment variable (set from the git tag by the release workflow) and is `dev` for local builds (`firmware/scripts/version.py`).
It is logged at boot and exposed as the standard Device Information Service Firmware Revision String (`0x180A` / `0x2A26`).

`platformio.ini` pins the core's `default.csv` partition table: NVS at `0x9000`, `otadata`, two 1.25 MB app slots (`app0`, `app1`) for OTA, SPIFFS and a core dump area.
The image is about 550 KB, so each slot has more than 50 % headroom.
Never move `nvs` (saved lamp state) or change the app slots: lamps in the field only get new app images, never a new partition table.

### Behavior

- Advertises as **Cloud Lamp** with the service UUID below, at a 20-40 ms interval for fast connects.
- Up to 3 simultaneous connections; advertising restarts after every connect and disconnect, so both phones can stay connected.
- Every change (from any phone, or from the sleep timer) is notified to all connected phones.
- Power and brightness changes fade smoothly; mode and color changes crossfade.
- Brightness is perceptual (roughly gamma 2), so low slider values stay usable as a night light.
- State is saved to NVS 2 s after the last change and restored on boot (the lamp fades in to the restored state).
- The sleep timer is not persisted; when it ends the lamp fades out over 15 s.
- For 3 minutes after power-on the lamp accepts a firmware update over BLE (see below).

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

## Firmware updates (OTA over BLE)

### Update a lamp

1. Open the app, tap the **...** menu > **Firmware**.
2. The sheet shows the installed version and the latest GitHub release. **Install** appears when the release is newer.
3. Unplug the lamp and plug it back in: it only accepts updates for 3 minutes after power-on. This is the consent step, so nobody nearby can flash it while it is just sitting there.
4. Tap **Install** within those 3 minutes and keep the app open near the lamp. The strip fills up in blue while data arrives, turns green when the image is verified, then the lamp restarts with the new firmware and the app confirms the new version.

If the transfer is interrupted (app closed, out of range, cancelled), the lamp keeps running its current firmware and shows red for 2 s; tap **Retry**.
If the update window has closed, the app asks you to re-plug the lamp.

### Cut a release

```sh
git tag -a v1.2.0 -m "Short, user-facing notes.
- One line per change."
git push origin v1.2.0
```

The annotated tag message becomes the release notes, which the app shows under "What's new" (inline Markdown only).

`.github/workflows/release.yml` builds the firmware with `CLOUD_LAMP_VERSION=1.2.0` and creates a GitHub Release with `cloud-lamp-1.2.0.bin` and `manifest.json` (`version`, `size`, `sha256`, `file`).
Tags with a suffix (`v1.2.0-rc.1`) become prereleases, which the app ignores (it reads `releases/latest`).
To test without a release, build locally and flash over USB, or temporarily publish a prerelease and promote it.

### Safety

- The image goes to the inactive app slot. The boot partition only changes after all bytes arrived, the SHA-256 matches the one announced in `begin`, and the ESP-IDF image check passes. The first 16 bytes of the image are written last, so a partial image is never bootable. An interrupted transfer leaves the running firmware untouched.
- Rollback: the core's prebuilt bootloader has `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE`. A freshly updated firmware boots in the "pending verify" state and is marked valid after it has run for 10 s with BLE up. If it crashes or resets before that, the bootloader boots the previous firmware again. A new firmware that runs but misbehaves later (for example BLE works for 10 s and then hangs) is not rolled back; flash it over USB in that case.
- Pulling the plug within 10 s of the first boot after an update also rolls back; just update again.
- The bootloader is not updated over the air; only the first USB flash installs it.
- Not covered yet: signed firmware. Anyone who can re-plug the lamp can install any valid ESP32-C3 image.

### OTA protocol

Service UUID: `5f4b0100-5d81-40a3-af81-42b35bd4e614`

| Characteristic | UUID | Properties | Value |
| --- | --- | --- | --- |
| Control | `5f4b0101-5d81-40a3-af81-42b35bd4e614` | read, write, notify | Requests (write) and status (read/notify), see below. |
| Data | `5f4b0102-5d81-40a3-af81-42b35bd4e614` | write without response | `seq` (u16 LE) + image bytes. `seq` starts at 0 after `begin` and increments per chunk (wraps at 65536). Payload up to ATT MTU - 5 bytes. |

The firmware also exposes the Device Information Service (`0x180A`) with Model Number (`0x2A24`, "Cloud Lamp"), Serial Number (`0x2A25`, the 12-digit factory MAC) and Firmware Revision (`0x2A26`).

Each lamp advertises as "Cloud Lamp" plus the last 4 hex digits of its MAC (e.g. "Cloud Lamp 1A2B"), so several lamps can be told apart. Firmware 0.1.0 advertises plain "Cloud Lamp".

Control requests (little-endian):

| Opcode | Request | Bytes | Meaning |
| --- | --- | --- | --- |
| `0x01` | begin | `01` + size (u32) + SHA-256 (32) | Start a transfer of `size` bytes. Only within the update window. The same phone may restart its own transfer. |
| `0x02` | commit | `02` | All bytes sent: verify size and SHA-256, activate the image and reboot after 1.5 s. |
| `0x03` | abort | `03` | Cancel the transfer; the running firmware stays. |

Status (12 bytes, read and notify):

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 1 | state: `0` idle, `1` receiving, `2` rebooting (image verified and activated), `3` failed |
| 1 | 1 | error code (below), `0` none |
| 2 | 4 | bytes received (u32) |
| 6 | 4 | total bytes (u32) |
| 10 | 2 | seconds left in the update window (u16), `0` = closed |

The lamp notifies the status when a transfer starts, every 4 KB, when all bytes have arrived, and on success or failure.
Rejected requests (wrong state, window closed, busy) are answered with a `failed` status notified only to the requesting phone; a running transfer continues.
Chunks that arrive after a failure or abort are dropped silently.
A transfer is aborted when the updating phone disconnects or sends no data for 20 s.

Error codes:

| Code | Name | Meaning |
| --- | --- | --- |
| 1 | window closed | `begin` outside the update window: re-plug the lamp and retry. |
| 2 | busy | Another phone is updating, or the lamp is about to reboot. |
| 3 | invalid size | Size is 0 or larger than the OTA slot. |
| 4 | invalid request | Unknown opcode, wrong length or empty chunk. |
| 5 | sequence | Chunk out of order (lost data). |
| 6 | flash | Flash write, image check or boot partition switch failed. |
| 7 | incomplete | `commit` before all bytes arrived, or more bytes than announced. |
| 8 | checksum | SHA-256 of the received image does not match. |
| 9 | not started | `commit` or `abort` without an active transfer. |
| 10 | timeout | No data for 20 s. |
| 11 | disconnected | The updating phone disconnected. |
| 12 | aborted | Cancelled by the app. |
| 13 | invalid image | The first byte is not the ESP image magic `0xE9`. |

Typical flow: read the status (window open?), write `begin`, wait for state `receiving`, stream chunks with write-without-response flow control, wait until `received == total`, write `commit`, wait for state `rebooting`, reconnect and read the firmware revision.

## Smart home (Wi-Fi + MQTT, Home Assistant)

Optional, firmware 0.3.0+.
Wi-Fi stays off until a lamp is configured, so lamps that only use the app behave exactly as before.
Configure a lamp in the app under ⋯ → **Smart Home**: Wi-Fi network, then the MQTT broker (in Home Assistant: the Mosquitto broker add-on plus the MQTT integration).
The lamp then appears in Home Assistant on its own, via MQTT discovery, and stays in sync with the app both ways.

Network code runs in its own FreeRTOS task (`connectivity.cpp`), so slow Wi-Fi or broker connects never stall the LEDs. Only 2.4 GHz Wi-Fi works (ESP32-C3).

### BLE Connectivity service `5f4b0200-5d81-40a3-af81-42b35bd4e614`

| Characteristic | UUID | Properties | Value |
|---|---|---|---|
| Config | `5f4b0201-…` | write | UTF-8 JSON settings, max 512 bytes (long write) |
| Status | `5f4b0202-…` | read, notify | UTF-8 JSON status, never contains passwords |

Config example:

```json
{"ssid":"Home","wifiPass":"…","mqttHost":"192.168.1.10","mqttPort":1883,"mqttUser":"lamp","mqttPass":"…"}
```

- Absent keys keep their stored value, so the broker can change without re-sending the Wi-Fi password.
- `"ssid":""` turns Wi-Fi and MQTT off and clears all stored settings.
- An empty `mqttHost` means Wi-Fi only. `mqttPort` defaults to 1883.
- Invalid JSON or values change nothing and set `"error":"invalid_config"` in the status.
- Settings persist in NVS (namespace `cloudnet`) and apply immediately, without a reboot.

Status example:

```json
{"wifi":"connected","ssid":"Home","ip":"192.168.1.42","mqtt":"failed","mqttError":"auth","mqttHost":"192.168.1.10","mqttPort":1883,"mqttUser":"lamp","hasWifiPass":true,"hasMqttPass":true}
```

- `wifi` and `mqtt`: `off`, `connecting`, `connected` or `failed`. Both keep retrying after `failed`.
- `mqttError` (only while `mqtt` is `failed`): `auth` (broker refused the login) or `unreachable`.
- A notification carries at most one MTU of data; read the characteristic when a notification is cut off.

### MQTT topics

`<serial>` is the 12-digit factory MAC (DIS `0x2A25`, e.g. `8CFD494B637C`).

| Topic | Direction | Payload |
|---|---|---|
| `cloudlamp/<serial>/availability` | lamp → broker, retained | `online` / `offline` (last will) |
| `cloudlamp/<serial>/state` | lamp → broker, retained | `{"state":"ON","brightness":120,"color_mode":"rgb","color":{"r":255,"g":140,"b":60},"effect":"Gradient","speed":100}` |
| `cloudlamp/<serial>/set` | broker → lamp | Home Assistant JSON light command: any of `state`, `brightness`, `color`, `effect`, `speed` |
| `cloudlamp/<serial>/speed/set` | broker → lamp | effect speed `1`–`255` |

- `color` is the lamp's color A; color B is only set from the app.
- Effects: `Solid`, `Gradient`, `Breathe`, `Drift`, `Rainbow`, `Candle` (the lamp modes).
- Discovery (retained, re-sent on every connect): `homeassistant/light/cloudlamp_<serial>/config` (JSON schema light, RGB, effects) and `homeassistant/number/cloudlamp_<serial>_speed/config` (effect speed slider). Both share one device named like the lamp, e.g. "Cloud Lamp 637C".

## iOS app

SwiftUI, CoreBluetooth, iOS 17+.
The project uses Xcode folder-synchronized groups, so new files under `ios/CloudLamp/` are picked up automatically.

What it does:

- On launch it reuses a lamp already connected to the phone, otherwise issues a pending connect to the remembered lamp and scans for the service UUID in parallel; the first lamp found is used if none is remembered.
- Reconnects automatically after a disconnect and re-syncs when the app comes back to the foreground.
- Shows the last known state instantly and replaces it with the lamp's values on connect.
- Slider and color picker writes are throttled to about 25 Hz (latest value wins) and use write-without-response.
- The toolbar menu has **Firmware** (version check and BLE update, see above) **Smart Home** (Wi-Fi and MQTT broker for Home Assistant, see above) and **Choose lamp**, a list of all lamps in range with their signal strength; the chosen lamp is remembered.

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

## CI

`.github/workflows/ci.yml` builds the firmware and the iOS app (simulator, unsigned) on every pull request and push to `main`.
`.github/workflows/release.yml` publishes firmware releases from `v*` tags (see "Cut a release").

## License

Code (firmware, iOS app, generator script) is MIT, see `LICENSE`.
The cloud lamp model itself is not part of this repo; see `enclosure/README.md`.
