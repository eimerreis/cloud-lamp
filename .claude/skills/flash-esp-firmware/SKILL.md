---
name: flash-esp-firmware
description: Flash Cloud Lamp firmware onto an ESP32-C3 Super Mini connected over USB and report the lamp's name and serial. Use when the user says a lamp/ESP is plugged in and should be flashed, set up, or updated over USB.
---

# Flash a lamp over USB

Assumes one ESP32-C3 Super Mini on USB (`/dev/cu.usbmodem*`) with a 6-LED strip, unless the user says otherwise.

## Steps

1. Check the board is there: `ls /dev/cu.usbmodem*`.
   - None: ask the user to plug it in (data cable; if it still doesn't show up, hold BOOT while plugging in).
   - Several: ask which one and pass `--port`.
2. Pick options from what the user said:
   - LED count: `--leds <n>` when the strip doesn't have 6 LEDs. Ask if unclear.
   - New, never-flashed board: add `--erase`. Never erase a lamp that is already in use (it deletes its saved colors and settings).
   - Default flashes the latest release tag. Use `--ref <tag|branch>` or `--current` (working tree, version "dev") only when asked.
3. Run from the repo root:
   ```sh
   firmware/scripts/flash.sh [--leds <n>] [--erase] [--ref <ref>]
   ```
   Takes about a minute (build plus upload).
4. Report from the boot log: lamp name (`Cloud Lamp XXXX`), serial number, firmware version and LED count.
   `nvs_open failed: NOT_FOUND` right after `--erase` is normal (nothing saved yet).

## Notes

- Over-the-air updates install the 6-LED release build; lamps with another LED count lose it on OTA until #16 lands.
- Upload fails to sync: hold BOOT while plugging in, then run again.
- More detail: README sections "Build and flash" and "Firmware updates".
