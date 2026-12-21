#include "identity.h"

#include <Arduino.h>
#include <esp_mac.h>

#include "config.h"

namespace identity {
namespace {

char gSerial[13];
char gName[32];
char gHostname[32];

}  // namespace

void begin() {
  uint8_t mac[6];
  esp_efuse_mac_get_default(mac);
  snprintf(gSerial, sizeof(gSerial), "%02X%02X%02X%02X%02X%02X", mac[0], mac[1], mac[2], mac[3],
           mac[4], mac[5]);
  snprintf(gName, sizeof(gName), "%s %02X%02X", config::kDeviceName, mac[4], mac[5]);
  snprintf(gHostname, sizeof(gHostname), "cloud-lamp-%02x%02x", mac[4], mac[5]);
}

const char* serial() { return gSerial; }
const char* name() { return gName; }
const char* hostname() { return gHostname; }

}  // namespace identity
