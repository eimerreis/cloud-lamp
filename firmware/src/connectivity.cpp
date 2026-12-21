#include "connectivity.h"

#include <ArduinoJson.h>
#include <NimBLEDevice.h>
#include <Preferences.h>
#include <PubSubClient.h>
#include <WiFi.h>

#include <atomic>
#include <mutex>

#include "config.h"
#include "identity.h"

namespace connectivity {
namespace {

// ---- settings -----------------------------------------------------------------

struct Settings {
  String ssid;
  String wifiPass;
  String mqttHost;
  uint16_t mqttPort = 1883;
  String mqttUser;
  String mqttPass;
};

constexpr const char* kPrefsNamespace = "cloudnet";

Settings loadSettings() {
  Settings s;
  Preferences prefs;
  if (!prefs.begin(kPrefsNamespace, /*readOnly=*/true)) return s;  // never configured
  s.ssid = prefs.getString("ssid", "");
  s.wifiPass = prefs.getString("wpass", "");
  s.mqttHost = prefs.getString("mhost", "");
  s.mqttPort = prefs.getUShort("mport", 1883);
  s.mqttUser = prefs.getString("muser", "");
  s.mqttPass = prefs.getString("mpass", "");
  prefs.end();
  return s;
}

void saveSettings(const Settings& s) {
  Preferences prefs;
  if (!prefs.begin(kPrefsNamespace, /*readOnly=*/false)) return;
  prefs.clear();
  if (!s.ssid.isEmpty()) {
    prefs.putString("ssid", s.ssid);
    prefs.putString("wpass", s.wifiPass);
    prefs.putString("mhost", s.mqttHost);
    prefs.putUShort("mport", s.mqttPort);
    prefs.putString("muser", s.mqttUser);
    prefs.putString("mpass", s.mqttPass);
  }
  prefs.end();
}

// Applies a Config write on top of `s`. Absent keys keep their value;
// "ssid":"" switches networking off and clears everything.
bool mergeConfigJson(const uint8_t* data, size_t len, Settings& s) {
  JsonDocument doc;
  if (deserializeJson(doc, data, len) != DeserializationError::Ok) return false;
  if (!doc.is<JsonObject>()) return false;

  auto text = [&doc](const char* key, String& field, size_t maxLen) {
    const JsonVariant v = doc[key];
    if (v.isNull()) return true;
    if (!v.is<const char*>()) return false;
    const char* value = v.as<const char*>();
    if (strlen(value) > maxLen) return false;
    field = value;
    return true;
  };
  if (!text("ssid", s.ssid, 32) || !text("wifiPass", s.wifiPass, 63) ||
      !text("mqttHost", s.mqttHost, 64) || !text("mqttUser", s.mqttUser, 64) ||
      !text("mqttPass", s.mqttPass, 64)) {
    return false;
  }
  const JsonVariant port = doc["mqttPort"];
  if (!port.isNull()) {
    if (!port.is<int>()) return false;
    const int value = port.as<int>();
    if (value < 1 || value > 65535) return false;
    s.mqttPort = static_cast<uint16_t>(value);
  }
  if (s.ssid.isEmpty()) s = Settings{};
  return true;
}

// ---- shared state (BLE host task <-> network task <-> main loop) -----------------

Lamp* gLamp = nullptr;

std::mutex gMutex;       // guards the three fields below
Settings gStored;        // latest accepted settings
bool gStoredDirty = false;
bool gConfigError = false;  // last Config write was rejected

std::atomic<uint32_t> gChanges{0};
std::atomic<bool> gStatusDirty{true};
std::atomic<NimBLECharacteristic*> gStatusChar{nullptr};

// ---- network task state (only touched by the network task) ---------------------

enum class Link : uint8_t { Off, Connecting, Connected, Failed };

const char* linkName(Link link) {
  switch (link) {
    case Link::Off: return "off";
    case Link::Connecting: return "connecting";
    case Link::Connected: return "connected";
    case Link::Failed: return "failed";
  }
  return "off";
}

constexpr const char* kEffects[kModeCount] = {"Solid",   "Gradient", "Breathe",
                                              "Drift",   "Rainbow",  "Candle"};

constexpr uint32_t kWifiFailAfterMs = 20000;   // not connected this long -> "failed"
constexpr uint32_t kWifiRetryMs = 30000;       // re-issue WiFi.begin while not connected
constexpr uint32_t kMqttBackoffMinMs = 2000;
constexpr uint32_t kMqttBackoffMaxMs = 60000;
constexpr uint16_t kMqttBufferSize = 1536;     // discovery payloads are ~700 bytes
constexpr uint32_t kTaskStackBytes = 8192;
constexpr uint32_t kTaskIntervalMs = 20;

Settings gSettings;
Link gWifi = Link::Off;
Link gMqtt = Link::Off;
const char* gMqttError = nullptr;  // "auth" | "unreachable" while gMqtt == Failed
uint32_t gWifiBeginMs = 0;
uint32_t gNextMqttAttemptMs = 0;
uint32_t gMqttBackoffMs = kMqttBackoffMinMs;
String gStatusJson;

WiFiClient gNet;
PubSubClient gMqttClient(gNet);

String gBaseTopic;
String gStateTopic;
String gSetTopic;
String gSpeedSetTopic;
String gAvailabilityTopic;

// ---- Wi-Fi ---------------------------------------------------------------------

void startWifi(uint32_t now) {
  if (WiFi.getMode() != WIFI_OFF) WiFi.disconnect(/*wifioff=*/true);
  if (gSettings.ssid.isEmpty()) {
    WiFi.mode(WIFI_OFF);
    gWifi = Link::Off;
    return;
  }
  WiFi.setHostname(identity::hostname());
  WiFi.mode(WIFI_STA);  // modem sleep stays on: required while BLE is active
  WiFi.setAutoReconnect(true);
  WiFi.begin(gSettings.ssid.c_str(), gSettings.wifiPass.c_str());
  gWifiBeginMs = now;
  gWifi = Link::Connecting;
  Serial.printf("[wifi] joining \"%s\"\n", gSettings.ssid.c_str());
}

void updateWifi(uint32_t now) {
  if (gSettings.ssid.isEmpty()) {
    gWifi = Link::Off;
    return;
  }
  if (WiFi.status() == WL_CONNECTED) {
    if (gWifi != Link::Connected) {
      Serial.printf("[wifi] connected, ip=%s\n", WiFi.localIP().toString().c_str());
    }
    gWifi = Link::Connected;
    gWifiBeginMs = now;
    return;
  }
  if (gWifi == Link::Connected) {
    Serial.println("[wifi] connection lost");
    gWifi = Link::Connecting;
    gWifiBeginMs = now;
  }
  const uint32_t waiting = now - gWifiBeginMs;
  if (waiting > kWifiFailAfterMs && gWifi != Link::Failed) {
    Serial.println("[wifi] cannot join (wrong password or network out of range)");
    gWifi = Link::Failed;
  }
  if (waiting > kWifiRetryMs) {
    WiFi.disconnect();
    WiFi.begin(gSettings.ssid.c_str(), gSettings.wifiPass.c_str());
    gWifiBeginMs = now - kWifiFailAfterMs;  // stay "failed" while retrying
  }
}

// ---- MQTT ----------------------------------------------------------------------

void publishJson(const String& topic, const JsonDocument& doc, bool retain) {
  String payload;
  serializeJson(doc, payload);
  gMqttClient.publish(topic.c_str(), reinterpret_cast<const uint8_t*>(payload.c_str()),
                      payload.length(), retain);
}

void addDevice(JsonDocument& doc) {
  JsonObject device = doc["device"].to<JsonObject>();
  device["identifiers"].to<JsonArray>().add(String("cloudlamp_") + identity::serial());
  device["name"] = identity::name();
  device["manufacturer"] = "eimerreis";
  device["model"] = "Cloud Lamp";
  device["sw_version"] = config::kFirmwareVersion;
  device["serial_number"] = identity::serial();
}

void publishDiscovery() {
  const String id = String("cloudlamp_") + identity::serial();

  JsonDocument light;
  light["name"] = nullptr;  // the entity takes the device name
  light["unique_id"] = id;
  light["schema"] = "json";
  light["command_topic"] = gSetTopic;
  light["state_topic"] = gStateTopic;
  light["availability_topic"] = gAvailabilityTopic;
  light["supported_color_modes"].to<JsonArray>().add("rgb");
  light["effect"] = true;
  JsonArray effects = light["effect_list"].to<JsonArray>();
  for (const char* effect : kEffects) effects.add(effect);
  addDevice(light);
  publishJson("homeassistant/light/" + id + "/config", light, true);

  JsonDocument speed;
  speed["name"] = "Effect speed";
  speed["unique_id"] = id + "_speed";
  speed["command_topic"] = gSpeedSetTopic;
  speed["state_topic"] = gStateTopic;
  speed["value_template"] = "{{ value_json.speed }}";
  speed["availability_topic"] = gAvailabilityTopic;
  speed["min"] = 1;
  speed["max"] = 255;
  speed["mode"] = "slider";
  speed["entity_category"] = "config";
  speed["icon"] = "mdi:speedometer";
  addDevice(speed);
  publishJson("homeassistant/number/" + id + "_speed/config", speed, true);
}

void publishState() {
  const LampState s = gLamp->snapshot();
  JsonDocument doc;
  doc["state"] = s.power ? "ON" : "OFF";
  doc["brightness"] = s.brightness;
  doc["color_mode"] = "rgb";
  JsonObject color = doc["color"].to<JsonObject>();
  color["r"] = s.colorA.r;
  color["g"] = s.colorA.g;
  color["b"] = s.colorA.b;
  doc["effect"] = kEffects[static_cast<uint8_t>(s.mode)];
  doc["speed"] = s.speed;
  publishJson(gStateTopic, doc, true);
}

void handleSetCommand(const uint8_t* payload, unsigned int length) {
  JsonDocument doc;
  if (deserializeJson(doc, payload, length) != DeserializationError::Ok) return;

  // Brightness/color/effect before power, so turning on fades to the new look.
  if (doc["brightness"].is<int>()) {
    const int value = doc["brightness"].as<int>();
    if (value <= 0) {
      gLamp->setPower(false);
    } else {
      gLamp->setBrightness(static_cast<uint8_t>(min(value, 255)));
    }
  }
  if (doc["color"].is<JsonObject>()) {
    const JsonObject c = doc["color"].as<JsonObject>();
    if (c["r"].is<int>() && c["g"].is<int>() && c["b"].is<int>()) {
      gLamp->setColorA({static_cast<uint8_t>(constrain(c["r"].as<int>(), 0, 255)),
                        static_cast<uint8_t>(constrain(c["g"].as<int>(), 0, 255)),
                        static_cast<uint8_t>(constrain(c["b"].as<int>(), 0, 255))});
    }
  }
  if (doc["effect"].is<const char*>()) {
    const char* effect = doc["effect"].as<const char*>();
    for (uint8_t i = 0; i < kModeCount; ++i) {
      if (strcmp(effect, kEffects[i]) == 0) gLamp->setMode(static_cast<Mode>(i));
    }
  }
  if (doc["speed"].is<int>()) {
    gLamp->setSpeed(static_cast<uint8_t>(constrain(doc["speed"].as<int>(), 1, 255)));
  }
  if (doc["state"].is<const char*>()) {
    const char* state = doc["state"].as<const char*>();
    if (strcmp(state, "ON") == 0) gLamp->setPower(true);
    if (strcmp(state, "OFF") == 0) gLamp->setPower(false);
  }
  // Always answer with the current state, even when nothing changed.
  gChanges.fetch_or(changed::kPower);
}

void onMqttMessage(char* topic, uint8_t* payload, unsigned int length) {
  if (gSetTopic == topic) return handleSetCommand(payload, length);
  if (gSpeedSetTopic == topic) {
    char text[8] = {};
    memcpy(text, payload, min<unsigned int>(length, sizeof(text) - 1));
    const int value = atoi(text);
    if (value >= 1 && value <= 255) gLamp->setSpeed(static_cast<uint8_t>(value));
    gChanges.fetch_or(changed::kSpeed);
  }
}

void stopMqtt() {
  if (gMqttClient.connected()) {
    gMqttClient.publish(gAvailabilityTopic.c_str(), "offline", true);
    gMqttClient.disconnect();
  }
  gMqtt = gSettings.mqttHost.isEmpty() ? Link::Off : Link::Connecting;
  gMqttError = nullptr;
  gNextMqttAttemptMs = millis();
  gMqttBackoffMs = kMqttBackoffMinMs;
}

void connectMqtt(uint32_t now) {
  // setServer keeps the pointer: gSettings is only changed by this task.
  gMqttClient.setServer(gSettings.mqttHost.c_str(), gSettings.mqttPort);
  const String clientId = String("cloudlamp-") + identity::serial();
  const bool hasUser = !gSettings.mqttUser.isEmpty();
  const bool ok = gMqttClient.connect(
      clientId.c_str(), hasUser ? gSettings.mqttUser.c_str() : nullptr,
      hasUser ? gSettings.mqttPass.c_str() : nullptr, gAvailabilityTopic.c_str(), 0, true,
      "offline");

  if (ok) {
    Serial.printf("[mqtt] connected to %s:%u\n", gSettings.mqttHost.c_str(), gSettings.mqttPort);
    gMqtt = Link::Connected;
    gMqttError = nullptr;
    gMqttBackoffMs = kMqttBackoffMinMs;
    gMqttClient.publish(gAvailabilityTopic.c_str(), "online", true);
    publishDiscovery();
    gMqttClient.subscribe(gSetTopic.c_str());
    gMqttClient.subscribe(gSpeedSetTopic.c_str());
    publishState();
    return;
  }

  const int rc = gMqttClient.state();
  const bool refused = rc == MQTT_CONNECT_BAD_CREDENTIALS || rc == MQTT_CONNECT_UNAUTHORIZED;
  Serial.printf("[mqtt] connect to %s:%u failed (rc=%d), retry in %lus\n",
                gSettings.mqttHost.c_str(), gSettings.mqttPort, rc,
                static_cast<unsigned long>(gMqttBackoffMs / 1000));
  gMqtt = Link::Failed;
  gMqttError = refused ? "auth" : "unreachable";
  gNextMqttAttemptMs = now + gMqttBackoffMs;
  gMqttBackoffMs = min(gMqttBackoffMs * 2, kMqttBackoffMaxMs);
}

void updateMqtt(uint32_t now) {
  if (gSettings.mqttHost.isEmpty()) {
    gMqtt = Link::Off;
    return;
  }
  if (gWifi != Link::Connected) {
    if (gMqtt == Link::Connected) gMqttClient.disconnect();
    if (gMqtt != Link::Failed) gMqtt = Link::Connecting;
    return;
  }
  if (gMqttClient.connected()) {
    gMqttClient.loop();
    if (gChanges.exchange(0) & (changed::kPersistent)) publishState();
    return;
  }
  if (gMqtt == Link::Connected) {
    Serial.println("[mqtt] connection lost");
    gMqtt = Link::Connecting;
    gNextMqttAttemptMs = now;
    gMqttBackoffMs = kMqttBackoffMinMs;
  }
  if (static_cast<int32_t>(now - gNextMqttAttemptMs) >= 0) connectMqtt(now);
}

// ---- status ----------------------------------------------------------------------

void refreshStatus(bool configError) {
  JsonDocument doc;
  doc["wifi"] = linkName(gWifi);
  if (!gSettings.ssid.isEmpty()) doc["ssid"] = gSettings.ssid;
  if (gWifi == Link::Connected) doc["ip"] = WiFi.localIP().toString();
  doc["mqtt"] = linkName(gMqtt);
  if (gMqttError != nullptr) doc["mqttError"] = gMqttError;
  if (!gSettings.mqttHost.isEmpty()) {
    doc["mqttHost"] = gSettings.mqttHost;
    doc["mqttPort"] = gSettings.mqttPort;
  }
  if (!gSettings.mqttUser.isEmpty()) doc["mqttUser"] = gSettings.mqttUser;
  doc["hasWifiPass"] = !gSettings.wifiPass.isEmpty();
  doc["hasMqttPass"] = !gSettings.mqttPass.isEmpty();
  if (configError) doc["error"] = "invalid_config";

  String json;
  serializeJson(doc, json);
  if (json == gStatusJson) return;
  gStatusJson = json;
  gStatusDirty = true;
}

void pushStatus() {
  NimBLECharacteristic* status = gStatusChar.load();
  if (status == nullptr || !gStatusDirty.exchange(false)) return;
  status->setValue(gStatusJson);
  // Values can exceed one notification; the app re-reads on every notify.
  status->notify();
}

// ---- task -------------------------------------------------------------------------

void applySettings(const Settings& next, uint32_t now) {
  const bool wifiChanged = next.ssid != gSettings.ssid || next.wifiPass != gSettings.wifiPass;
  const bool mqttChanged = next.mqttHost != gSettings.mqttHost ||
                           next.mqttPort != gSettings.mqttPort ||
                           next.mqttUser != gSettings.mqttUser ||
                           next.mqttPass != gSettings.mqttPass;
  if (!wifiChanged && !mqttChanged) return;

  stopMqtt();
  gSettings = next;
  gMqtt = gSettings.mqttHost.isEmpty() ? Link::Off : Link::Connecting;
  if (wifiChanged) startWifi(now);
  Serial.printf("[net] settings updated: wifi=%s mqtt=%s\n",
                gSettings.ssid.isEmpty() ? "off" : "on", gSettings.mqttHost.isEmpty() ? "off" : "on");
}

void step(uint32_t now) {
  Settings next;
  bool dirty = false;
  bool configError = false;
  {
    std::lock_guard<std::mutex> lock(gMutex);
    if (gStoredDirty) {
      next = gStored;
      gStoredDirty = false;
      dirty = true;
    }
    configError = gConfigError;
  }
  if (dirty) {
    saveSettings(next);
    applySettings(next, now);
  }
  updateWifi(now);
  updateMqtt(now);
  refreshStatus(configError);
  pushStatus();
}

void networkTask(void* /*arg*/) {
  const uint32_t now = millis();
  if (!gSettings.ssid.isEmpty()) startWifi(now);
  for (;;) {
    step(millis());
    vTaskDelay(pdMS_TO_TICKS(kTaskIntervalMs));
  }
}

// ---- BLE ------------------------------------------------------------------------

class ConfigCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& /*info*/) override {
    const NimBLEAttValue value = c->getValue();
    {
      std::lock_guard<std::mutex> lock(gMutex);
      Settings next = gStored;
      if (mergeConfigJson(value.data(), value.size(), next)) {
        gStored = next;
        gStoredDirty = true;
        gConfigError = false;
      } else {
        gConfigError = true;
        Serial.println("[net] rejected invalid config write");
      }
    }
    c->setValue("");  // don't keep secrets in the attribute table
  }
};

ConfigCallbacks gConfigCallbacks;

}  // namespace

void begin(Lamp& lamp) {
  gLamp = &lamp;
  gSettings = loadSettings();
  gStored = gSettings;

  gBaseTopic = String("cloudlamp/") + identity::serial();
  gStateTopic = gBaseTopic + "/state";
  gSetTopic = gBaseTopic + "/set";
  gSpeedSetTopic = gBaseTopic + "/speed/set";
  gAvailabilityTopic = gBaseTopic + "/availability";

  gMqttClient.setBufferSize(kMqttBufferSize);
  gMqttClient.setCallback(onMqttMessage);
  gMqtt = gSettings.mqttHost.isEmpty() ? Link::Off : Link::Connecting;

  Serial.printf("[net] wifi=%s mqtt=%s\n", gSettings.ssid.isEmpty() ? "off" : "configured",
                gSettings.mqttHost.isEmpty() ? "off" : "configured");
  xTaskCreate(networkTask, "net", kTaskStackBytes, nullptr, 1, nullptr);
}

void addService(NimBLEServer* server) {
  NimBLEService* service = server->createService(kServiceUuid);
  NimBLECharacteristic* configChar =
      service->createCharacteristic(kConfigUuid, NIMBLE_PROPERTY::WRITE, 512);
  configChar->setCallbacks(&gConfigCallbacks);
  NimBLECharacteristic* status = service->createCharacteristic(
      kStatusUuid, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY, 512);
  status->setValue("{}");
  gStatusChar = status;
  gStatusDirty = true;
}

void publish(uint32_t changeFlags) {
  if (changeFlags != 0) gChanges.fetch_or(changeFlags);
}

}  // namespace connectivity
