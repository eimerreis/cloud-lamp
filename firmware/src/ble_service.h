#pragma once

#include <Arduino.h>

#include "lamp.h"

// BLE GATT service exposing the lamp state. See README.md for the protocol.
//
// Every characteristic supports read, write and notify. Writes are applied to
// the Lamp; the main loop then calls publish() with the resulting change flags,
// which updates the characteristic values and notifies all subscribed
// centrals, so every connected phone stays in sync.
namespace ble {

// 128-bit UUIDs. Part of the protocol: keep in sync with the iOS app.
constexpr const char* kServiceUuid = "5f4b0001-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kPowerUuid = "5f4b0002-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kBrightnessUuid = "5f4b0003-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kModeUuid = "5f4b0004-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kColorsUuid = "5f4b0005-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kSpeedUuid = "5f4b0006-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kSleepUuid = "5f4b0007-5d81-40a3-af81-42b35bd4e614";

void begin(Lamp& lamp);

// Pushes the characteristics named by `changeFlags` (changed::k*) to all
// subscribed centrals.
void publish(uint32_t changeFlags);

// Returns and clears flags for characteristics that received an invalid write
// and must be re-published with the real value.
uint32_t takeRefreshRequests();

uint8_t connectedCount();

}  // namespace ble
