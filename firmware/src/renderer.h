#pragma once

#include <FastLED.h>

#include "config.h"
#include "lamp_state.h"

// Drives the LED strip: renders the active mode, crossfades between frames and
// ramps the overall level for smooth power/brightness changes.
class Renderer {
 public:
  void begin();

  // Sets the perceptual output level (0-255) to fade towards. `fullRampMs` is
  // the time a full 0 -> 255 ramp would take; smaller steps finish sooner.
  void setLevelTarget(uint8_t level, uint32_t fullRampMs);

  // Call every loop iteration; renders at most once per frame interval.
  void update(const LampState& state, uint32_t nowMs);

  // Firmware update feedback, drawn instead of update() while an update runs.
  enum class UpdateView : uint8_t { Progress, Success, Failure };
  void showUpdate(UpdateView view, float progress, uint32_t nowMs);

 private:
  void renderFrame(const LampState& state);
  void advanceLevel(uint32_t dtMs);

  CRGB leds_[config::kLedCount];   // what is on the strip
  CRGB frame_[config::kLedCount];  // freshly rendered target frame

  float level_ = 0.0f;  // current perceptual level
  float targetLevel_ = 0.0f;
  float levelRatePerMs_ = 255.0f / config::kPowerFadeMs;

  uint32_t phase_ = 0;  // animation phase, advances with effect speed
  uint32_t lastFrameMs_ = 0;
  bool darkShown_ = false;
};
