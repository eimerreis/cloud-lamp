#pragma once

#include <Arduino.h>

// Hardware and tuning constants. Values marked "build flag" can be overridden
// in platformio.ini without touching code.
namespace config {

// ---- LEDs ------------------------------------------------------------------
#ifndef NUM_LEDS
#define NUM_LEDS 6  // build flag
#endif
#ifndef LED_DATA_PIN
#define LED_DATA_PIN 4  // build flag
#endif
#ifndef MAX_MILLIAMPS
#define MAX_MILLIAMPS 500  // build flag
#endif
#ifndef LED_VOLTS
#define LED_VOLTS 5  // build flag
#endif

constexpr uint16_t kLedCount = NUM_LEDS;
constexpr uint8_t kLedDataPin = LED_DATA_PIN;
constexpr uint32_t kMaxMilliamps = MAX_MILLIAMPS;
constexpr uint8_t kLedVolts = LED_VOLTS;

static_assert(kLedCount > 0, "NUM_LEDS must be at least 1");

// ---- Rendering -------------------------------------------------------------
constexpr uint32_t kFrameIntervalMs = 16;  // ~60 fps
// Per-frame blend amount (0-255) from the shown frame towards the freshly
// rendered one. Smooths mode/color changes into short crossfades.
constexpr uint8_t kCrossfadeAmount = 40;

// ---- Fades (ms for a full 0 -> 255 ramp) ------------------------------------
constexpr uint32_t kPowerFadeMs = 700;
constexpr uint32_t kBrightnessFadeMs = 180;
constexpr uint32_t kSleepFadeMs = 15000;  // gentle fade when the sleep timer fires

// ---- Persistence -----------------------------------------------------------
constexpr uint32_t kSaveDebounceMs = 2000;

// ---- BLE -------------------------------------------------------------------
constexpr const char* kDeviceName = "Cloud Lamp";
// Advertising interval in 0.625 ms units. Short interval = fast (re)connects.
constexpr uint16_t kAdvMinInterval = 32;  // 20 ms
constexpr uint16_t kAdvMaxInterval = 64;  // 40 ms

// ---- Misc ------------------------------------------------------------------
constexpr uint32_t kSerialBaudRate = 115200;
constexpr uint32_t kMaxSleepSeconds = 12UL * 60UL * 60UL;  // 12 h

}  // namespace config
