#include "storage.h"

#include <Preferences.h>

#include "config.h"

namespace storage {
namespace {

constexpr const char* kNamespace = "cloudlamp";
constexpr const char* kKey = "state";
// Bump when the record layout changes; old records are then ignored.
constexpr uint8_t kRecordVersion = 1;

struct __attribute__((packed)) Record {
  uint8_t version;
  uint8_t power;
  uint8_t brightness;
  uint8_t mode;
  uint8_t colorA[3];
  uint8_t colorB[3];
  uint8_t speed;
};

}  // namespace

bool load(LampState& state) {
  Preferences prefs;
  if (!prefs.begin(kNamespace, /*readOnly=*/true)) return false;
  Record record{};
  const size_t read = prefs.getBytes(kKey, &record, sizeof(record));
  prefs.end();

  if (read != sizeof(record) || record.version != kRecordVersion) return false;
  if (record.mode >= kModeCount) return false;

  state.power = record.power != 0;
  state.brightness = record.brightness;
  state.mode = static_cast<Mode>(record.mode);
  state.colorA = {record.colorA[0], record.colorA[1], record.colorA[2]};
  state.colorB = {record.colorB[0], record.colorB[1], record.colorB[2]};
  state.speed = record.speed == 0 ? 1 : record.speed;
  return true;
}

void save(const LampState& state) {
  const Record record{
      kRecordVersion,
      static_cast<uint8_t>(state.power ? 1 : 0),
      state.brightness,
      static_cast<uint8_t>(state.mode),
      {state.colorA.r, state.colorA.g, state.colorA.b},
      {state.colorB.r, state.colorB.g, state.colorB.b},
      state.speed,
  };
  Preferences prefs;
  if (!prefs.begin(kNamespace, /*readOnly=*/false)) return;
  prefs.putBytes(kKey, &record, sizeof(record));
  prefs.end();
}

}  // namespace storage
