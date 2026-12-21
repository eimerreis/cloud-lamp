// Cloud Lamp: BLE-controlled night light on an ESP32-C3 Super Mini.
//
// Data flow: BLE writes -> Lamp (thread-safe state + change flags)
//            loop: change flags -> fades, debounced NVS save, BLE notifications
//            loop: Renderer draws the current state at ~60 fps.
//            BLE OTA (ota.h) runs beside it and takes over the strip while
//            an update is in progress.
//            Optional Wi-Fi + MQTT (connectivity.h) runs in its own task and
//            mirrors the state to Home Assistant.

#include <Arduino.h>

#include "ble_service.h"
#include "config.h"
#include "connectivity.h"
#include "identity.h"
#include "lamp.h"
#include "ota.h"
#include "renderer.h"
#include "storage.h"

namespace {

Lamp lamp;
Renderer renderer;

bool saveDirty = false;
uint32_t lastChangeMs = 0;

uint8_t targetLevel(const LampState& s) { return s.power ? s.brightness : 0; }

void logState(const LampState& s, uint32_t flags) {
  Serial.printf("[lamp] changes=0x%02lx power=%u brightness=%u mode=%u A=%02x%02x%02x B=%02x%02x%02x speed=%u sleep=%lus\n",
                static_cast<unsigned long>(flags), s.power ? 1u : 0u,
                static_cast<unsigned>(s.brightness), static_cast<unsigned>(s.mode), s.colorA.r,
                s.colorA.g, s.colorA.b, s.colorB.r, s.colorB.g, s.colorB.b,
                static_cast<unsigned>(s.speed),
                static_cast<unsigned long>(lamp.sleepRemainingSeconds()));
}

void saveState(const LampState& state) {
  storage::save(state);
  saveDirty = false;
  Serial.println("[nvs] state saved");
}

// Firmware update feedback takes over the strip; otherwise draw the lamp.
void render(const LampState& state, uint32_t now) {
  const ota::Status update = ota::status();
  switch (update.state) {
    case ota::State::Receiving: {
      const float progress =
          update.total ? static_cast<float>(update.received) / static_cast<float>(update.total) : 0.0f;
      return renderer.showUpdate(Renderer::UpdateView::Progress, progress, now);
    }
    case ota::State::Rebooting:
      return renderer.showUpdate(Renderer::UpdateView::Success, 1.0f, now);
    case ota::State::Failed:
      if (now - update.changedMs < config::kOtaFailureShowMs) {
        return renderer.showUpdate(Renderer::UpdateView::Failure, 0.0f, now);
      }
      break;
    case ota::State::Idle:
      break;
  }
  renderer.update(state, now);
}

}  // namespace

void setup() {
  Serial.begin(config::kSerialBaudRate);
  delay(200);
  ota::logBootInfo();

  LampState initial;
  const bool restored = storage::load(initial);
  lamp.begin(initial);
  identity::begin();

  renderer.begin();
  renderer.setLevelTarget(targetLevel(initial), config::kPowerFadeMs);  // fade in on boot

  connectivity::begin(lamp);
  ble::begin(lamp);

  Serial.printf("[boot] leds=%u pin=%u budget=%umA state=%s\n",
                static_cast<unsigned>(config::kLedCount),
                static_cast<unsigned>(config::kLedDataPin),
                static_cast<unsigned>(config::kMaxMilliamps), restored ? "restored" : "defaults");
  logState(initial, 0);
}

void loop() {
  const uint32_t now = millis();
  const bool sleepFired = lamp.tick(now);

  const uint32_t changes = lamp.takeChanges();
  const LampState state = lamp.snapshot();

  if (changes != 0) {
    if (changes & changed::kPower) {
      renderer.setLevelTarget(targetLevel(state),
                              sleepFired ? config::kSleepFadeMs : config::kPowerFadeMs);
    } else if (changes & changed::kBrightness) {
      renderer.setLevelTarget(targetLevel(state), config::kBrightnessFadeMs);
    }

    if (changes & changed::kPersistent) {
      saveDirty = true;
      lastChangeMs = now;
    }
    logState(state, changes);
  }

  ble::publish(changes | ble::takeRefreshRequests());
  connectivity::publish(changes);
  ota::loop(now);

  // Debounced persistence: slider drags produce many writes, NVS gets one.
  if (saveDirty && now - lastChangeMs >= config::kSaveDebounceMs) {
    saveState(state);
  }

  if (ota::rebootDue(now)) {
    if (saveDirty) saveState(state);  // keep the latest settings across the update
    Serial.println("[ota] rebooting into the new firmware");
    Serial.flush();
    ESP.restart();
  }

  render(state, now);
  delay(1);  // yield to the idle task / BLE host
}
