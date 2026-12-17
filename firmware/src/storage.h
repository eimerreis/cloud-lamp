#pragma once

#include "lamp_state.h"

// Persists LampState in NVS (ESP32 Preferences).
namespace storage {

// Loads the saved state into `state`. Leaves `state` untouched (defaults) when
// nothing valid is stored. Returns true when a saved state was restored.
bool load(LampState& state);

void save(const LampState& state);

}  // namespace storage
