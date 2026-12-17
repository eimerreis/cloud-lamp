#include "lamp.h"

#include "config.h"

namespace {

bool sameColor(const Rgb& x, const Rgb& y) {
  return x.r == y.r && x.g == y.g && x.b == y.b;
}

}  // namespace

void Lamp::begin(const LampState& initial) {
  portENTER_CRITICAL(&mux_);
  state_ = initial;
  sleepDeadlineMs_ = 0;
  changes_ = 0;
  portEXIT_CRITICAL(&mux_);
}

LampState Lamp::snapshot() const {
  portENTER_CRITICAL(&mux_);
  LampState copy = state_;
  portEXIT_CRITICAL(&mux_);
  return copy;
}

void Lamp::markChanged(uint32_t flags) {
  // Caller holds the lock.
  changes_ |= flags;
}

void Lamp::setPower(bool on) {
  portENTER_CRITICAL(&mux_);
  if (state_.power != on) {
    state_.power = on;
    markChanged(changed::kPower);
  }
  // Switching off manually also cancels a pending sleep timer.
  if (!on && sleepDeadlineMs_ != 0) {
    sleepDeadlineMs_ = 0;
    markChanged(changed::kSleep);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setBrightness(uint8_t value) {
  portENTER_CRITICAL(&mux_);
  if (state_.brightness != value) {
    state_.brightness = value;
    markChanged(changed::kBrightness);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setMode(Mode mode) {
  portENTER_CRITICAL(&mux_);
  if (state_.mode != mode) {
    state_.mode = mode;
    markChanged(changed::kMode);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setColors(Rgb a, Rgb b) {
  portENTER_CRITICAL(&mux_);
  if (!sameColor(state_.colorA, a) || !sameColor(state_.colorB, b)) {
    state_.colorA = a;
    state_.colorB = b;
    markChanged(changed::kColors);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setColorA(Rgb a) {
  portENTER_CRITICAL(&mux_);
  if (!sameColor(state_.colorA, a)) {
    state_.colorA = a;
    markChanged(changed::kColors);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setSpeed(uint8_t value) {
  if (value == 0) value = 1;
  portENTER_CRITICAL(&mux_);
  if (state_.speed != value) {
    state_.speed = value;
    markChanged(changed::kSpeed);
  }
  portEXIT_CRITICAL(&mux_);
}

void Lamp::setSleepSeconds(uint32_t seconds) {
  if (seconds > config::kMaxSleepSeconds) seconds = config::kMaxSleepSeconds;
  const uint32_t now = millis();
  portENTER_CRITICAL(&mux_);
  // millis() is never 0 after boot in practice, but keep 0 reserved for "off".
  sleepDeadlineMs_ = seconds == 0 ? 0 : (now + seconds * 1000UL) | 1UL;
  markChanged(changed::kSleep);
  portEXIT_CRITICAL(&mux_);
}

uint32_t Lamp::sleepRemainingSeconds() const {
  const uint32_t now = millis();
  portENTER_CRITICAL(&mux_);
  const uint32_t deadline = sleepDeadlineMs_;
  portEXIT_CRITICAL(&mux_);
  if (deadline == 0) return 0;
  const int32_t remainingMs = static_cast<int32_t>(deadline - now);
  if (remainingMs <= 0) return 0;
  return (static_cast<uint32_t>(remainingMs) + 999UL) / 1000UL;  // round up
}

bool Lamp::tick(uint32_t nowMs) {
  bool fired = false;
  portENTER_CRITICAL(&mux_);
  if (sleepDeadlineMs_ != 0 && static_cast<int32_t>(sleepDeadlineMs_ - nowMs) <= 0) {
    sleepDeadlineMs_ = 0;
    markChanged(changed::kSleep);
    if (state_.power) {
      state_.power = false;
      markChanged(changed::kPower);
    }
    fired = true;
  }
  portEXIT_CRITICAL(&mux_);
  return fired;
}

uint32_t Lamp::takeChanges() {
  portENTER_CRITICAL(&mux_);
  const uint32_t flags = changes_;
  changes_ = 0;
  portEXIT_CRITICAL(&mux_);
  return flags;
}
