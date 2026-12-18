#pragma once

#include <Arduino.h>

class NimBLEServer;

// Firmware updates over BLE. See README.md ("OTA protocol") for the wire format.
//
// The app writes `begin(size, sha256)` to the control characteristic, streams
// sequenced chunks to the data characteristic and then writes `commit`. The
// image goes to the inactive OTA slot through the Arduino Update library; the
// boot partition only changes after the full image matched size and SHA-256,
// so an interrupted transfer leaves the running firmware untouched.
//
// Updates may only start within config::kOtaWindowSeconds after power-on.
//
// BLE callbacks run on the NimBLE host task, loop() on the Arduino loop task;
// the transfer state is guarded by a mutex (flash writes must not run inside
// a spinlock critical section).
namespace ota {

// 128-bit UUIDs. Part of the protocol: keep in sync with the iOS app.
constexpr const char* kServiceUuid = "5f4b0100-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kControlUuid = "5f4b0101-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kDataUuid = "5f4b0102-5d81-40a3-af81-42b35bd4e614";

// Values are part of the protocol: never renumber.
enum class State : uint8_t {
  Idle = 0,
  Receiving = 1,
  Rebooting = 2,  // image verified and activated; the lamp reboots shortly
  Failed = 3,     // see Error; the running firmware is untouched
};

// Values are part of the protocol: never renumber.
enum class Error : uint8_t {
  None = 0,
  WindowClosed = 1,   // begin outside the update window after power-on
  Busy = 2,           // another phone is updating, or the lamp is rebooting
  InvalidSize = 3,    // size 0 or larger than the OTA slot
  InvalidRequest = 4, // unknown opcode or wrong length
  Sequence = 5,       // chunk out of order
  Flash = 6,          // flash erase/write or image activation failed
  Incomplete = 7,     // commit before all bytes arrived, or too many bytes
  Checksum = 8,       // SHA-256 mismatch
  NotStarted = 9,     // data or commit without an active transfer
  Timeout = 10,       // no data for config::kOtaIdleTimeoutMs
  Disconnected = 11,  // the updating phone disconnected
  Aborted = 12,       // abort requested by the app
  InvalidImage = 13,  // not an ESP32 app image
};

struct Status {
  State state = State::Idle;
  Error error = Error::None;
  uint32_t received = 0;
  uint32_t total = 0;
  uint32_t changedMs = 0;  // millis() of the last state change
};

// Logs the running partition and version. Call early in setup().
void logBootInfo();

// Adds the OTA service to `server`. Call before advertising starts.
void addService(NimBLEServer* server);

// Call from the server's onDisconnect callback.
void handleDisconnect(uint16_t connHandle);

// Call every loop iteration: sends status notifications, aborts stalled
// transfers and confirms a freshly updated firmware (rollback protection).
void loop(uint32_t nowMs);

Status status();

// True once a verified image was activated and the reboot delay has passed.
bool rebootDue(uint32_t nowMs);

}  // namespace ota
