#include "renderer.h"

namespace {

CRGB toCrgb(const Rgb& c) { return CRGB(c.r, c.g, c.b); }

// Maps a 16-bit angle to 0-255 via a sine wave.
uint8_t wave8(uint16_t angle) {
  return static_cast<uint8_t>((static_cast<int32_t>(sin16(angle)) + 32768) >> 8);
}

}  // namespace

void Renderer::begin() {
  FastLED.addLeds<WS2812B, config::kLedDataPin, GRB>(leds_, config::kLedCount);
  FastLED.setMaxPowerInVoltsAndMilliamps(config::kLedVolts, config::kMaxMilliamps);
  // Temporal dithering can produce visible flicker at the very low levels a
  // night light runs at, so keep the output stable instead.
  FastLED.setDither(DISABLE_DITHER);
  FastLED.setBrightness(0);
  fill_solid(leds_, config::kLedCount, CRGB::Black);
  FastLED.show();
}

void Renderer::setLevelTarget(uint8_t level, uint32_t fullRampMs) {
  targetLevel_ = level;
  levelRatePerMs_ = 255.0f / static_cast<float>(fullRampMs == 0 ? 1 : fullRampMs);
}

void Renderer::advanceLevel(uint32_t dtMs) {
  const float step = levelRatePerMs_ * static_cast<float>(dtMs);
  if (level_ < targetLevel_) {
    level_ = min(level_ + step, targetLevel_);
  } else if (level_ > targetLevel_) {
    level_ = max(level_ - step, targetLevel_);
  }
}

void Renderer::update(const LampState& state, uint32_t nowMs) {
  const uint32_t dt = nowMs - lastFrameMs_;
  if (dt < config::kFrameIntervalMs) return;
  lastFrameMs_ = nowMs;
  const uint32_t clampedDt = min<uint32_t>(dt, 100);  // avoid jumps after stalls

  advanceLevel(clampedDt);

  // Fully off and already dark: nothing to do.
  if (level_ <= 0.0f && targetLevel_ <= 0.0f) {
    if (darkShown_) return;
    FastLED.setBrightness(0);
    FastLED.show();
    darkShown_ = true;
    return;
  }
  darkShown_ = false;

  phase_ += clampedDt * state.speed;
  renderFrame(state);
  for (uint16_t i = 0; i < config::kLedCount; ++i) {
    nblend(leds_[i], frame_[i], config::kCrossfadeAmount);
  }

  // Perceptual level -> PWM duty (approx. gamma 2). dim8_video keeps 1 -> 1 so
  // the lowest slider step still glows.
  FastLED.setBrightness(dim8_video(static_cast<uint8_t>(level_ + 0.5f)));
  FastLED.show();
}

void Renderer::showUpdate(UpdateView view, float progress, uint32_t nowMs) {
  if (nowMs - lastFrameMs_ < config::kFrameIntervalMs) return;
  lastFrameMs_ = nowMs;
  darkShown_ = false;

  const uint16_t n = config::kLedCount;
  switch (view) {
    case UpdateView::Progress: {
      // Slow fill along the strip; the LED at the edge glows partially and
      // breathes gently so a stalled transfer is still visibly "alive".
      const float filled = constrain(progress, 0.0f, 1.0f) * n;
      const uint8_t pulse = 120 + scale8(wave8(static_cast<uint16_t>(nowMs * 20)), 135);
      for (uint16_t i = 0; i < n; ++i) {
        const float part = constrain(filled - i, 0.0f, 1.0f);
        CRGB c(40, 120, 255);
        if (part >= 1.0f) {
          frame_[i] = c;
        } else {
          c.nscale8_video(max<uint8_t>(static_cast<uint8_t>(part * 255.0f), 24));
          c.nscale8_video(pulse);
          frame_[i] = c;
        }
      }
      break;
    }
    case UpdateView::Success:
      fill_solid(frame_, n, CRGB(40, 255, 90));
      break;
    case UpdateView::Failure:
      fill_solid(frame_, n, CRGB(255, 30, 10));
      break;
  }
  for (uint16_t i = 0; i < n; ++i) {
    nblend(leds_[i], frame_[i], config::kCrossfadeAmount);
  }
  FastLED.setBrightness(dim8_video(150));
  FastLED.show();
}

void Renderer::renderFrame(const LampState& state) {
  const uint16_t n = config::kLedCount;
  const CRGB a = toCrgb(state.colorA);
  const CRGB b = toCrgb(state.colorB);

  switch (state.mode) {
    case Mode::Solid:
      fill_solid(frame_, n, a);
      break;

    case Mode::Gradient:
      if (n == 1) {
        frame_[0] = blend(a, b, 128);
      } else {
        for (uint16_t i = 0; i < n; ++i) {
          frame_[i] = blend(a, b, static_cast<uint8_t>((i * 255UL) / (n - 1)));
        }
      }
      break;

    case Mode::Breathe: {
      // speed 100 -> ~10 s per breath. Never fully dark: 35 % .. 100 %.
      const uint8_t w = wave8(static_cast<uint16_t>(phase_ >> 4));
      const uint8_t level = 90 + scale8(w, 165);
      CRGB c = a;
      c.nscale8_video(level);
      fill_solid(frame_, n, c);
      break;
    }

    case Mode::Drift: {
      // One A -> B -> A wave spread along the strip, slowly sliding.
      const uint16_t base = static_cast<uint16_t>(phase_ >> 5);
      for (uint16_t i = 0; i < n; ++i) {
        const uint16_t angle = base + static_cast<uint16_t>((i * 65536UL) / n);
        frame_[i] = blend(a, b, wave8(angle));
      }
      break;
    }

    case Mode::Rainbow: {
      // Pastel hues, a third of the color wheel across the strip.
      const uint8_t hue = static_cast<uint8_t>(phase_ >> 14);
      const uint8_t spread = n > 1 ? static_cast<uint8_t>(85 / n) : 0;
      for (uint16_t i = 0; i < n; ++i) {
        frame_[i] = CHSV(hue + i * spread, 170, 255);
      }
      break;
    }

    case Mode::Candle: {
      // Smooth noise per LED; dips also lose some green, i.e. glow redder.
      const uint32_t t = phase_ >> 7;
      for (uint16_t i = 0; i < n; ++i) {
        const uint8_t noise = inoise8(static_cast<uint16_t>(i * 97), static_cast<uint16_t>(t));
        const uint8_t level = qadd8(110, scale8(noise, 145));
        CRGB c = a;
        c.nscale8_video(level);
        c.g = scale8_video(c.g, level);
        frame_[i] = c;
      }
      break;
    }
  }
}
