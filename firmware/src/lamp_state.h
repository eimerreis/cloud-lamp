#pragma once

#include <Arduino.h>

// Lamp modes. Values are part of the BLE protocol: never renumber.
enum class Mode : uint8_t {
  Solid = 0,     // color A everywhere
  Gradient = 1,  // static gradient A -> B across the strip
  Breathe = 2,   // color A slowly breathing
  Drift = 3,     // A/B gradient slowly drifting along the strip
  Rainbow = 4,   // soft pastel rainbow drift
  Candle = 5,    // warm flicker based on color A
};
constexpr uint8_t kModeCount = 6;

struct Rgb {
  uint8_t r;
  uint8_t g;
  uint8_t b;
};

// Persistent, user-controlled state. The sleep timer is runtime-only.
struct LampState {
  bool power = true;
  uint8_t brightness = 120;  // 0-255, perceptual (gamma applied on output)
  Mode mode = Mode::Solid;
  Rgb colorA = {255, 140, 60};   // warm white-ish amber
  Rgb colorB = {110, 80, 255};   // soft violet
  uint8_t speed = 100;           // 1-255, effect speed
};

// Bit flags describing which fields changed. Also used to decide which BLE
// characteristics to notify.
namespace changed {
constexpr uint32_t kPower = 1u << 0;
constexpr uint32_t kBrightness = 1u << 1;
constexpr uint32_t kMode = 1u << 2;
constexpr uint32_t kColors = 1u << 3;
constexpr uint32_t kSpeed = 1u << 4;
constexpr uint32_t kSleep = 1u << 5;
constexpr uint32_t kPersistent = kPower | kBrightness | kMode | kColors | kSpeed;
}  // namespace changed
