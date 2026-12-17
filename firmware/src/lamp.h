#pragma once

#include <Arduino.h>

#include "lamp_state.h"

// Thread-safe owner of the lamp state.
//
// BLE callbacks run on the NimBLE host task while rendering runs on the
// Arduino loop task, so every access goes through a short critical section.
// Each setter records which fields changed; the main loop collects those flags
// with takeChanges() to drive fades, persistence and BLE notifications.
class Lamp {
 public:
  void begin(const LampState& initial);

  LampState snapshot() const;

  void setPower(bool on);
  void setBrightness(uint8_t value);
  void setMode(Mode mode);
  void setColors(Rgb a, Rgb b);
  void setColorA(Rgb a);
  void setSpeed(uint8_t value);

  // 0 cancels the timer. Values are clamped to config::kMaxSleepSeconds.
  void setSleepSeconds(uint32_t seconds);
  uint32_t sleepRemainingSeconds() const;

  // Call regularly. Returns true exactly once when the sleep timer fires
  // (power has then been switched off).
  bool tick(uint32_t nowMs);

  // Returns and clears the accumulated change flags (see changed::k*).
  uint32_t takeChanges();

 private:
  void markChanged(uint32_t flags);

  mutable portMUX_TYPE mux_ = portMUX_INITIALIZER_UNLOCKED;
  LampState state_;
  uint32_t sleepDeadlineMs_ = 0;  // 0 = no timer
  uint32_t changes_ = 0;
};
