#pragma once

#include <Arduino.h>

#include "lamp.h"

class NimBLEServer;

// Optional Wi-Fi + MQTT link to Home Assistant. See README.md ("Smart home").
//
// Wi-Fi stays off until the app writes settings to the Config characteristic,
// so lamps that are never configured behave exactly like BLE-only lamps.
// Once configured, the lamp joins Wi-Fi, connects to the MQTT broker,
// announces itself via Home Assistant MQTT discovery and mirrors every state
// change in both directions (BLE app <-> lamp <-> Home Assistant).
//
// Network work (Wi-Fi, blocking MQTT connects) runs in its own FreeRTOS task
// so the LED render loop never stalls. BLE writes only hand over validated
// settings; the task applies them.
namespace connectivity {

// 128-bit UUIDs. Part of the protocol: keep in sync with the iOS app.
constexpr const char* kServiceUuid = "5f4b0200-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kConfigUuid = "5f4b0201-5d81-40a3-af81-42b35bd4e614";
constexpr const char* kStatusUuid = "5f4b0202-5d81-40a3-af81-42b35bd4e614";

// Loads the stored settings and starts the network task.
void begin(Lamp& lamp);

// Adds the BLE Connectivity service (Config + Status characteristics).
void addService(NimBLEServer* server);

// Call from the main loop with the lamp's change flags (changed::k*);
// changed state is published to MQTT.
void publish(uint32_t changeFlags);

}  // namespace connectivity
