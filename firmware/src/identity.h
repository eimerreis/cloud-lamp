#pragma once

// Per-lamp identity derived from the factory MAC, so lamps can be told apart
// (BLE name, DIS serial number, MQTT topics, Home Assistant device).
namespace identity {

// Call once before any getter.
void begin();

// All 12 hex digits of the factory MAC, e.g. "8CFD494B637C".
const char* serial();

// "Cloud Lamp" plus the last 4 hex digits, e.g. "Cloud Lamp 637C".
const char* name();

// DNS-safe lowercase hostname, e.g. "cloud-lamp-637c".
const char* hostname();

}  // namespace identity
