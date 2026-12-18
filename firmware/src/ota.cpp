#include "ota.h"

#include <NimBLEDevice.h>
#include <Update.h>
#include <esp_image_format.h>
#include <esp_ota_ops.h>
#include <esp_timer.h>
#include <mbedtls/sha256.h>

#include <atomic>
#include <cstring>
#include <mutex>

#include "config.h"

// The Arduino core calls this before setup(). Returning true keeps a freshly
// updated firmware in the "pending verify" state until we confirm it in
// loop(); if it resets before that, the bootloader boots the previous slot.
extern "C" bool verifyRollbackLater() { return true; }

namespace ota {
namespace {

// Control opcodes (app -> lamp). Part of the protocol: never renumber.
constexpr uint8_t kOpBegin = 0x01;   // + size (u32 LE) + SHA-256 (32 bytes)
constexpr uint8_t kOpCommit = 0x02;
constexpr uint8_t kOpAbort = 0x03;
constexpr size_t kBeginLength = 1 + 4 + 32;
constexpr size_t kChunkHeaderLength = 2;  // sequence number (u16 LE)
constexpr size_t kStatusLength = 12;

NimBLECharacteristic* gControl = nullptr;
NimBLECharacteristic* gData = nullptr;

std::mutex gMutex;  // guards everything below
Status gStatus;
uint16_t gOwner = BLE_HS_CONN_HANDLE_NONE;  // connection running the transfer
uint16_t gNextSequence = 0;
uint32_t gLastDataMs = 0;
uint32_t gNotifiedProgress = 0;
uint8_t gExpectedSha[32] = {};
mbedtls_sha256_context gSha;
bool gShaActive = false;

std::atomic<bool> gStatusDirty{false};
bool gConfirmed = false;  // loop task only

uint32_t readU32(const uint8_t* d) {
  return static_cast<uint32_t>(d[0]) | (static_cast<uint32_t>(d[1]) << 8) |
         (static_cast<uint32_t>(d[2]) << 16) | (static_cast<uint32_t>(d[3]) << 24);
}

void writeU32(uint8_t* d, uint32_t v) {
  d[0] = static_cast<uint8_t>(v);
  d[1] = static_cast<uint8_t>(v >> 8);
  d[2] = static_cast<uint8_t>(v >> 16);
  d[3] = static_cast<uint8_t>(v >> 24);
}

// Seconds since power-on, immune to the 49-day millis() wrap.
uint32_t uptimeSeconds() { return static_cast<uint32_t>(esp_timer_get_time() / 1000000LL); }

uint32_t windowRemainingSeconds() {
  const uint32_t up = uptimeSeconds();
  return up < config::kOtaWindowSeconds ? config::kOtaWindowSeconds - up : 0;
}

void shaReset() {
  if (gShaActive) mbedtls_sha256_free(&gSha);
  gShaActive = false;
}

void encodeStatus(const Status& s, uint8_t (&out)[kStatusLength]) {
  const uint32_t window = windowRemainingSeconds();
  out[0] = static_cast<uint8_t>(s.state);
  out[1] = static_cast<uint8_t>(s.error);
  writeU32(out + 2, s.received);
  writeU32(out + 6, s.total);
  out[10] = static_cast<uint8_t>(window);
  out[11] = static_cast<uint8_t>(window >> 8);
}

// ---- state transitions (call with gMutex held) ------------------------------

void setState(State state, Error error) {
  gStatus.state = state;
  gStatus.error = error;
  gStatus.changedMs = millis();
  gStatusDirty = true;
}

// Ends the active transfer (if any). The running firmware stays untouched.
void failLocked(Error error) {
  if (gStatus.state == State::Receiving) {
    Update.abort();
    shaReset();
  }
  Serial.printf("[ota] failed: error=%u after %lu/%lu bytes\n", static_cast<unsigned>(error),
                static_cast<unsigned long>(gStatus.received),
                static_cast<unsigned long>(gStatus.total));
  gOwner = BLE_HS_CONN_HANDLE_NONE;
  setState(State::Failed, error);
}

// Refuses a request that does not fit the current state. Only the requesting
// phone is told (state Failed + error); an active transfer continues.
void rejectLocked(uint16_t conn, Error error) {
  Serial.printf("[ota] rejected request: error=%u\n", static_cast<unsigned>(error));
  Status reply = gStatus;
  reply.state = State::Failed;
  reply.error = error;
  uint8_t value[kStatusLength];
  encodeStatus(reply, value);
  gControl->notify(value, sizeof(value), conn);
}

void beginLocked(uint16_t conn, const uint8_t* d, size_t len) {
  if (len != kBeginLength) return rejectLocked(conn, Error::InvalidRequest);
  if (gStatus.state == State::Rebooting) return rejectLocked(conn, Error::Busy);
  if (gStatus.state == State::Receiving && gOwner != conn) return rejectLocked(conn, Error::Busy);
  if (windowRemainingSeconds() == 0) return rejectLocked(conn, Error::WindowClosed);

  const uint32_t size = readU32(d + 1);
  const esp_partition_t* slot = esp_ota_get_next_update_partition(nullptr);
  if (size == 0 || slot == nullptr || size > slot->size) {
    return rejectLocked(conn, Error::InvalidSize);
  }

  if (gStatus.state == State::Receiving) {
    Update.abort();  // the same phone restarts its transfer
    shaReset();
  }
  gStatus.received = 0;
  gStatus.total = size;
  if (!Update.begin(size, U_FLASH)) {
    Serial.printf("[ota] Update.begin failed: %s\n", Update.errorString());
    gStatus.state = State::Idle;
    return failLocked(Error::Flash);
  }

  memcpy(gExpectedSha, d + 5, sizeof(gExpectedSha));
  mbedtls_sha256_init(&gSha);
  mbedtls_sha256_starts_ret(&gSha, /*is224=*/0);
  gShaActive = true;

  gOwner = conn;
  gNextSequence = 0;
  gLastDataMs = millis();
  gNotifiedProgress = 0;
  setState(State::Receiving, Error::None);
  Serial.printf("[ota] begin: %lu bytes into %s\n", static_cast<unsigned long>(size), slot->label);
}

void commitLocked(uint16_t conn) {
  if (gStatus.state != State::Receiving) return rejectLocked(conn, Error::NotStarted);
  if (gOwner != conn) return rejectLocked(conn, Error::Busy);
  if (gStatus.received != gStatus.total) return failLocked(Error::Incomplete);

  uint8_t actual[32];
  mbedtls_sha256_finish_ret(&gSha, actual);
  shaReset();
  if (memcmp(actual, gExpectedSha, sizeof(actual)) != 0) return failLocked(Error::Checksum);

  // Writes the image header last, validates the image and switches the boot
  // partition. Only now does the next boot run the new firmware.
  if (!Update.end(/*evenIfRemaining=*/false)) {
    Serial.printf("[ota] Update.end failed: %s\n", Update.errorString());
    return failLocked(Error::Flash);
  }
  gOwner = BLE_HS_CONN_HANDLE_NONE;
  setState(State::Rebooting, Error::None);
  Serial.println("[ota] image verified and activated, rebooting");
}

void abortLocked(uint16_t conn) {
  if (gStatus.state != State::Receiving) return rejectLocked(conn, Error::NotStarted);
  if (gOwner != conn) return rejectLocked(conn, Error::Busy);
  failLocked(Error::Aborted);
}

void dataLocked(uint16_t conn, const uint8_t* d, size_t len) {
  // Chunks still in flight after a failure or abort are expected: drop them.
  if (gStatus.state != State::Receiving || gOwner != conn) return;
  if (len <= kChunkHeaderLength) return failLocked(Error::InvalidRequest);

  const uint16_t sequence = static_cast<uint16_t>(d[0] | (d[1] << 8));
  if (sequence != gNextSequence) return failLocked(Error::Sequence);

  const uint8_t* payload = d + kChunkHeaderLength;
  const size_t payloadLen = len - kChunkHeaderLength;
  if (payloadLen > gStatus.total - gStatus.received) return failLocked(Error::Incomplete);
  if (gStatus.received == 0 && payload[0] != ESP_IMAGE_HEADER_MAGIC) {
    return failLocked(Error::InvalidImage);
  }

  if (Update.write(const_cast<uint8_t*>(payload), payloadLen) != payloadLen) {
    Serial.printf("[ota] Update.write failed: %s\n", Update.errorString());
    return failLocked(Error::Flash);
  }
  mbedtls_sha256_update_ret(&gSha, payload, payloadLen);

  ++gNextSequence;  // wraps at 65536 on both sides
  gStatus.received += payloadLen;
  gLastDataMs = millis();
  if (gStatus.received - gNotifiedProgress >= config::kOtaProgressStep ||
      gStatus.received == gStatus.total) {
    gNotifiedProgress = gStatus.received;
    gStatusDirty = true;
  }
}

// ---- BLE glue ---------------------------------------------------------------

void refreshControlValue() {
  Status s;
  {
    std::lock_guard<std::mutex> lock(gMutex);
    s = gStatus;
  }
  uint8_t value[kStatusLength];
  encodeStatus(s, value);
  gControl->setValue(value, sizeof(value));
}

class Callbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& info) override {
    const NimBLEAttValue value = c->getValue();
    const uint8_t* d = value.data();
    const size_t len = value.size();
    const uint16_t conn = info.getConnHandle();

    std::lock_guard<std::mutex> lock(gMutex);
    if (c == gData) return dataLocked(conn, d, len);
    if (len == 0) return rejectLocked(conn, Error::InvalidRequest);
    switch (d[0]) {
      case kOpBegin:
        return beginLocked(conn, d, len);
      case kOpCommit:
        return len == 1 ? commitLocked(conn) : rejectLocked(conn, Error::InvalidRequest);
      case kOpAbort:
        return len == 1 ? abortLocked(conn) : rejectLocked(conn, Error::InvalidRequest);
      default:
        return rejectLocked(conn, Error::InvalidRequest);
    }
  }

  void onRead(NimBLECharacteristic* c, NimBLEConnInfo& /*info*/) override {
    // The remaining update window changes every second; refresh on demand.
    if (c == gControl) refreshControlValue();
  }
};

Callbacks gCallbacks;

const char* imageStateName(esp_ota_img_states_t state) {
  switch (state) {
    case ESP_OTA_IMG_NEW: return "new";
    case ESP_OTA_IMG_PENDING_VERIFY: return "pending-verify";
    case ESP_OTA_IMG_VALID: return "valid";
    case ESP_OTA_IMG_INVALID: return "invalid";
    case ESP_OTA_IMG_ABORTED: return "aborted";
    default: return "undefined";
  }
}

void confirmRunningApp() {
  const esp_partition_t* running = esp_ota_get_running_partition();
  esp_ota_img_states_t state;
  if (esp_ota_get_state_partition(running, &state) != ESP_OK) return;
  if (state != ESP_OTA_IMG_PENDING_VERIFY) return;
  if (esp_ota_mark_app_valid_cancel_rollback() == ESP_OK) {
    Serial.printf("[ota] firmware %s confirmed, rollback cancelled\n", config::kFirmwareVersion);
  }
}

}  // namespace

void logBootInfo() {
  const esp_partition_t* running = esp_ota_get_running_partition();
  esp_ota_img_states_t state = ESP_OTA_IMG_UNDEFINED;
  esp_ota_get_state_partition(running, &state);
  Serial.printf("[boot] firmware %s, slot %s (%s), update window %lus\n", config::kFirmwareVersion,
                running ? running->label : "?", imageStateName(state),
                static_cast<unsigned long>(config::kOtaWindowSeconds));
}

void addService(NimBLEServer* server) {
  NimBLEService* service = server->createService(kServiceUuid);
  gControl = service->createCharacteristic(
      kControlUuid, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::NOTIFY);
  gData = service->createCharacteristic(kDataUuid, NIMBLE_PROPERTY::WRITE_NR);
  gControl->setCallbacks(&gCallbacks);
  gData->setCallbacks(&gCallbacks);
  refreshControlValue();
}

void handleDisconnect(uint16_t connHandle) {
  std::lock_guard<std::mutex> lock(gMutex);
  if (gStatus.state == State::Receiving && gOwner == connHandle) failLocked(Error::Disconnected);
}

void loop(uint32_t nowMs) {
  {
    std::lock_guard<std::mutex> lock(gMutex);
    if (gStatus.state == State::Receiving && nowMs - gLastDataMs > config::kOtaIdleTimeoutMs) {
      failLocked(Error::Timeout);
    }
  }

  if (gStatusDirty.exchange(false) && gControl != nullptr) {
    refreshControlValue();
    gControl->notify();
  }

  if (!gConfirmed && nowMs >= config::kOtaConfirmAfterMs) {
    gConfirmed = true;
    confirmRunningApp();
  }
}

Status status() {
  std::lock_guard<std::mutex> lock(gMutex);
  return gStatus;
}

bool rebootDue(uint32_t nowMs) {
  const Status s = status();
  return s.state == State::Rebooting && nowMs - s.changedMs >= config::kOtaRebootDelayMs;
}

}  // namespace ota
