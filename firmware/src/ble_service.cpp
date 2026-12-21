#include "ble_service.h"

#include <NimBLEDevice.h>
#include <esp_mac.h>

#include <atomic>

#include "config.h"
#include "ota.h"

namespace ble {
namespace {

Lamp* gLamp = nullptr;
NimBLEServer* gServer = nullptr;
NimBLECharacteristic* gPower = nullptr;
NimBLECharacteristic* gBrightness = nullptr;
NimBLECharacteristic* gMode = nullptr;
NimBLECharacteristic* gColors = nullptr;
NimBLECharacteristic* gSpeed = nullptr;
NimBLECharacteristic* gSleep = nullptr;
std::atomic<uint32_t> gRefresh{0};

void requestRefresh(uint32_t flags) { gRefresh.fetch_or(flags); }

// Per-lamp identity from the factory MAC, so the app can tell lamps apart.
// Serial: all 12 hex digits. Name: "Cloud Lamp" plus the last 4 digits.
char gSerial[13];
char gName[32];

void initIdentity() {
  uint8_t mac[6];
  esp_efuse_mac_get_default(mac);
  snprintf(gSerial, sizeof(gSerial), "%02X%02X%02X%02X%02X%02X", mac[0], mac[1], mac[2], mac[3],
           mac[4], mac[5]);
  snprintf(gName, sizeof(gName), "%s %02X%02X", config::kDeviceName, mac[4], mac[5]);
}

void restartAdvertising() {
  if (gServer->getConnectedCount() < CONFIG_BT_NIMBLE_MAX_CONNECTIONS) {
    NimBLEDevice::startAdvertising();
  }
}

// ---- value encoding ---------------------------------------------------------

void writeValues(uint32_t flags) {
  const LampState s = gLamp->snapshot();
  if (flags & changed::kPower) {
    const uint8_t v = s.power ? 1 : 0;
    gPower->setValue(&v, 1);
  }
  if (flags & changed::kBrightness) {
    gBrightness->setValue(&s.brightness, 1);
  }
  if (flags & changed::kMode) {
    const uint8_t v = static_cast<uint8_t>(s.mode);
    gMode->setValue(&v, 1);
  }
  if (flags & changed::kColors) {
    const uint8_t v[6] = {s.colorA.r, s.colorA.g, s.colorA.b, s.colorB.r, s.colorB.g, s.colorB.b};
    gColors->setValue(v, sizeof(v));
  }
  if (flags & changed::kSpeed) {
    gSpeed->setValue(&s.speed, 1);
  }
  if (flags & changed::kSleep) {
    const uint32_t r = gLamp->sleepRemainingSeconds();
    const uint8_t v[4] = {static_cast<uint8_t>(r), static_cast<uint8_t>(r >> 8),
                          static_cast<uint8_t>(r >> 16), static_cast<uint8_t>(r >> 24)};
    gSleep->setValue(v, sizeof(v));
  }
}

// ---- callbacks --------------------------------------------------------------

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* server, NimBLEConnInfo& info) override {
    Serial.printf("[ble] connected %s (%u total)\n", info.getAddress().toString().c_str(),
                  static_cast<unsigned>(server->getConnectedCount()));
    // Ask for a snappy connection interval (15-30 ms, within Apple's limits).
    server->updateConnParams(info.getConnHandle(), 12, 24, 0, 400);
    // Advertising stops on connect; resume so the second phone can join.
    restartAdvertising();
  }

  void onDisconnect(NimBLEServer* server, NimBLEConnInfo& info, int reason) override {
    Serial.printf("[ble] disconnected %s reason=%d (%u left)\n",
                  info.getAddress().toString().c_str(), reason,
                  static_cast<unsigned>(server->getConnectedCount()));
    ota::handleDisconnect(info.getConnHandle());
    restartAdvertising();
  }
};

class WriteCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& /*info*/) override {
    const NimBLEAttValue value = c->getValue();
    const uint8_t* d = value.data();
    const size_t len = value.size();

    if (c == gPower) {
      if (len == 1 && d[0] <= 1) return gLamp->setPower(d[0] == 1);
      return requestRefresh(changed::kPower);
    }
    if (c == gBrightness) {
      if (len == 1) return gLamp->setBrightness(d[0]);
      return requestRefresh(changed::kBrightness);
    }
    if (c == gMode) {
      if (len == 1 && d[0] < kModeCount) return gLamp->setMode(static_cast<Mode>(d[0]));
      return requestRefresh(changed::kMode);
    }
    if (c == gColors) {
      if (len == 6) return gLamp->setColors({d[0], d[1], d[2]}, {d[3], d[4], d[5]});
      if (len == 3) {
        gLamp->setColorA({d[0], d[1], d[2]});
        return requestRefresh(changed::kColors);  // value must hold all 6 bytes again
      }
      return requestRefresh(changed::kColors);
    }
    if (c == gSpeed) {
      if (len == 1 && d[0] > 0) return gLamp->setSpeed(d[0]);
      return requestRefresh(changed::kSpeed);
    }
    if (c == gSleep) {
      if (len == 4) {
        const uint32_t seconds = static_cast<uint32_t>(d[0]) | (static_cast<uint32_t>(d[1]) << 8) |
                                 (static_cast<uint32_t>(d[2]) << 16) |
                                 (static_cast<uint32_t>(d[3]) << 24);
        return gLamp->setSleepSeconds(seconds);
      }
      return requestRefresh(changed::kSleep);
    }
  }

  void onRead(NimBLECharacteristic* c, NimBLEConnInfo& /*info*/) override {
    // The remaining sleep time changes continuously; refresh it on demand.
    if (c == gSleep) writeValues(changed::kSleep);
  }
};

ServerCallbacks gServerCallbacks;
WriteCallbacks gWriteCallbacks;

NimBLECharacteristic* addCharacteristic(NimBLEService* service, const char* uuid,
                                        bool writeWithoutResponse) {
  uint32_t props = NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::NOTIFY;
  if (writeWithoutResponse) props |= NIMBLE_PROPERTY::WRITE_NR;
  NimBLECharacteristic* c = service->createCharacteristic(uuid, props);
  c->setCallbacks(&gWriteCallbacks);
  return c;
}

}  // namespace

void begin(Lamp& lamp) {
  gLamp = &lamp;

  initIdentity();
  NimBLEDevice::init(gName);
  NimBLEDevice::setPower(9);  // dBm, max for the C3
  // Larger ATT MTU = bigger OTA chunks. Must not exceed
  // CONFIG_BT_NIMBLE_ATT_PREFERRED_MTU (255 by default).
  NimBLEDevice::setMTU(255);

  gServer = NimBLEDevice::createServer();
  gServer->setCallbacks(&gServerCallbacks);
  gServer->advertiseOnDisconnect(false);  // handled in onDisconnect

  NimBLEService* service = gServer->createService(kServiceUuid);
  gPower = addCharacteristic(service, kPowerUuid, false);
  gBrightness = addCharacteristic(service, kBrightnessUuid, true);
  gMode = addCharacteristic(service, kModeUuid, false);
  gColors = addCharacteristic(service, kColorsUuid, true);
  gSpeed = addCharacteristic(service, kSpeedUuid, true);
  gSleep = addCharacteristic(service, kSleepUuid, false);
  writeValues(changed::kPersistent | changed::kSleep);

  // Standard Device Information Service: the app reads the firmware version.
  NimBLEService* info = gServer->createService(NimBLEUUID(static_cast<uint16_t>(0x180A)));
  info->createCharacteristic(NimBLEUUID(static_cast<uint16_t>(0x2A24)), NIMBLE_PROPERTY::READ)
      ->setValue(config::kDeviceName);
  info->createCharacteristic(NimBLEUUID(static_cast<uint16_t>(0x2A25)), NIMBLE_PROPERTY::READ)
      ->setValue(gSerial);
  info->createCharacteristic(NimBLEUUID(static_cast<uint16_t>(0x2A26)), NIMBLE_PROPERTY::READ)
      ->setValue(config::kFirmwareVersion);

  ota::addService(gServer);

  // The 128-bit service UUID fills most of the 31-byte advertisement, so the
  // name goes into the scan response (iOS scans actively in the foreground).
  NimBLEAdvertisementData advData;
  advData.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  advData.addServiceUUID(NimBLEUUID(kServiceUuid));
  NimBLEAdvertisementData scanData;
  scanData.setName(gName);

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->setAdvertisementData(advData);
  adv->setScanResponseData(scanData);
  adv->setMinInterval(config::kAdvMinInterval);
  adv->setMaxInterval(config::kAdvMaxInterval);
  adv->start();

  Serial.printf("[ble] advertising as \"%s\" (serial %s)\n", gName, gSerial);
}

void publish(uint32_t changeFlags) {
  if (changeFlags == 0) return;
  writeValues(changeFlags);
  if (gServer->getConnectedCount() == 0) return;
  if (changeFlags & changed::kPower) gPower->notify();
  if (changeFlags & changed::kBrightness) gBrightness->notify();
  if (changeFlags & changed::kMode) gMode->notify();
  if (changeFlags & changed::kColors) gColors->notify();
  if (changeFlags & changed::kSpeed) gSpeed->notify();
  if (changeFlags & changed::kSleep) gSleep->notify();
}

uint32_t takeRefreshRequests() { return gRefresh.exchange(0); }

uint8_t connectedCount() { return gServer ? gServer->getConnectedCount() : 0; }

}  // namespace ble
