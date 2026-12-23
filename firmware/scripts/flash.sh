#!/usr/bin/env bash
# Flash Cloud Lamp firmware to an ESP32-C3 connected over USB.
#
# Usage: firmware/scripts/flash.sh [options]
#   --ref <git ref>   tag/branch/commit to flash (default: latest v* release tag)
#   --current         flash the working tree as it is (version "dev")
#   --leds <n>        number of LEDs on the strip (default: 6)
#   --erase           wipe the whole flash first (new boards; deletes saved lamp state)
#   --port <device>   serial port (default: the only /dev/cu.usbmodem* device)
#
# Builds in a temporary git worktree, so your checkout is never touched
# (except with --current). Prints the lamp's boot log at the end: its name
# ("Cloud Lamp XXXX"), serial number and LED count.
set -euo pipefail

repo="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
ref=""
current=false
leds=6
erase=false
port=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ref) ref="$2"; shift 2 ;;
    --current) current=true; shift ;;
    --leds) leds="$2"; shift 2 ;;
    --erase) erase=true; shift ;;
    --port) port="$2"; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

[[ "$leds" =~ ^[0-9]+$ && "$leds" -ge 1 ]] || { echo "--leds must be a positive number" >&2; exit 2; }

pio="$(command -v pio || true)"
[[ -n "$pio" ]] || pio="$HOME/.platformio/penv/bin/pio"
[[ -x "$pio" ]] || { echo "PlatformIO not found (pio)" >&2; exit 1; }
# A Python with pyserial for reading the boot log: PlatformIO ships one.
python=""
for candidate in "$HOME/.platformio/penv/bin/python" "$(head -1 "$pio" | sed -n 's/^#!//p')" python3; do
  if [[ -n "$candidate" ]] && "$candidate" -c "import serial" >/dev/null 2>&1; then python="$candidate"; break; fi
done

find_port() {
  local ports=(/dev/cu.usbmodem*)
  [[ -e "${ports[0]}" ]] || return 1
  if [[ ${#ports[@]} -gt 1 ]]; then
    echo "several USB serial devices found (${ports[*]}); pass --port" >&2
    return 2
  fi
  echo "${ports[0]}"
}

if [[ -z "$port" ]]; then
  port="$(find_port)" || { echo "no ESP found on USB (/dev/cu.usbmodem*). Plug it in, or hold BOOT while plugging in." >&2; exit 1; }
fi

workdir=""
cleanup() {
  if [[ -n "$workdir" ]]; then git -C "$repo" worktree remove --force "$workdir" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

if $current; then
  fwdir="$repo/firmware"
  version="dev"
  [[ "$leds" == 6 ]] || { echo "--leds with --current: edit NUM_LEDS in platformio.ini instead" >&2; exit 2; }
else
  git -C "$repo" fetch --quiet --tags origin || echo "warning: git fetch failed, using local refs" >&2
  if [[ -z "$ref" ]]; then
    ref="$(git -C "$repo" tag --list 'v*' --sort=-v:refname | head -1)"
    [[ -n "$ref" ]] || { echo "no release tag found; pass --ref" >&2; exit 1; }
  fi
  version="$(git -C "$repo" describe --tags --exact-match "$ref" 2>/dev/null || true)"
  version="${version#v}"
  [[ -n "$version" ]] || version="dev"
  workdir="$(mktemp -d -t cloud-lamp-flash)"
  rmdir "$workdir"
  git -C "$repo" worktree add --quiet --detach "$workdir" "$ref"
  fwdir="$workdir/firmware"
  sed -i.bak "s/-D NUM_LEDS=[0-9]*/-D NUM_LEDS=$leds/" "$fwdir/platformio.ini"
fi

echo "==> Flashing ${ref:-working tree} (version $version, $leds LEDs) to $port"
cd "$fwdir"
export CLOUD_LAMP_VERSION="$version"
if $erase; then
  "$pio" run -e cloud_lamp -t erase --upload-port "$port" | tail -1
fi
"$pio" run -e cloud_lamp -t upload --upload-port "$port" | grep -E "SUCCESS|FAILED|Error" || true

# The USB device re-enumerates after the reset; wait for it, then read the boot log.
sleep 2
for _ in 1 2 3 4 5; do port="$(find_port 2>/dev/null)" && break; sleep 1; done
[[ -n "$port" ]] || { echo "board did not come back on USB" >&2; exit 1; }

echo "==> Boot log"
[[ -n "$python" ]] || { echo "no Python with pyserial found; skipping the boot log"; exit 0; }
"$python" - "$port" <<'PY'
import sys, time, serial
port = sys.argv[1]
# Opening the native USB-CDC port resets the C3, so the boot log follows.
s = serial.Serial()
s.port, s.baudrate, s.timeout, s.dtr, s.rts = port, 115200, 0.2, False, False
s.open()
end, buf = time.time() + 6, b""
while time.time() < end:
    buf += s.read(4096)
lines = [l.strip() for l in buf.decode(errors="replace").splitlines()]
shown = [l for l in lines if l.startswith(("[boot]", "[ble]", "[net]"))]
print("\n".join(shown) or "no boot log received (unplug and replug the lamp to check it)")
PY
