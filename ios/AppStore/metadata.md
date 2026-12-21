# App Store metadata

Source of truth for the App Store Connect listing. Copy each block into the matching field.

## App Information

| Field | Value |
| --- | --- |
| Name | Cloud Lamp - Nachtlicht |
| Subtitle (30) | Bluetooth night light control |
| Primary category | Utilities |
| Secondary category | Lifestyle |
| Content rights | Does not contain, show, or access third-party content |
| Age rating | 4+ (all answers None / No) |
| Price | Free, all countries |

## App Privacy

- Data collection: "No, we do not collect data from this app".
- Privacy policy URL: https://www.eimerreis.de/projects/cloud-lamp#privacy-policy

## Version 1.0

**Promotional text (170)**

```
Turn your 3D-printed cloud into a smart night light. Colors, gradients, gentle effects and a sleep timer, all over Bluetooth, no account needed.
```

**Description (4000)**

```
Cloud Lamp controls a DIY cloud night light: a 3D-printed cloud with an ESP32-C3 and an LED strip inside. Open the app and it connects to your lamp in a second, no Wi-Fi, no account, no cloud service.

LIGHT THE WAY YOU LIKE
• Switch the lamp on and off and set the brightness
• Pick a solid color or blend two colors into a gradient
• Effects: breathe, drift, rainbow and a cozy candle flicker
• Adjust the effect speed

FALL ASLEEP GENTLY
• Sleep timer that fades the light out softly when it ends

ALWAYS UP TO DATE
• Install new lamp firmware over Bluetooth, straight from the app
• If an update fails, the lamp falls back to its previous firmware

PRIVATE BY DESIGN
• No account, no tracking, no analytics
• Your phone talks directly to the lamp

Cloud Lamp is a hobby project and fully open source. Firmware, app and the 3D-printable back plate are on GitHub: github.com/eimerreis/cloud-lamp

Note: this app needs a Cloud Lamp built with the open-source firmware. It does not control other smart lights.
```

**Keywords (100)**

```
night light,nightlight,lamp,cloud,led,esp32,bluetooth,ble,diy,kids,sleep timer,ambient,maker
```

**Support URL:** https://www.eimerreis.de/projects/cloud-lamp#support

**Marketing URL:** https://www.eimerreis.de/projects/cloud-lamp

**Copyright:** 2026 Moritz Frölich

**Screenshots:** `screenshots-6.3/` (1206 × 2622) for the required "iPhone with Dynamic Island (medium display)" slot. App Store Connect no longer accepts 1320 × 2868 there.

To recreate them, run a Debug build in an iPhone 17 Pro simulator with the launch argument `-demoLamp <preset>` (`warm`, `gradient`, `drift`, `sleep`, `firmware`). It shows a fake connected lamp, because the simulator has no Bluetooth.

## Version 1.1

**What's New in This Version (4000)**

```
- Several lamps? Choose which one to control from the ⋯ menu. Each lamp now shows its own code, like "Cloud Lamp 637C" (update the lamp's firmware to 0.2.0 under ⋯ → Firmware).
- When the lamp is off, changing a setting now gives a gentle buzz and a wiggle of the cloud, so you know to tap it first.
- A sleepy zzz floats above the cloud while the lamp is on.
```

## App Review Information

- Sign-in required: No.
- Contact: owner's name, phone and email (filled in App Store Connect, not stored here).

**Notes**

```
Cloud Lamp controls custom hardware: a DIY night light (ESP32-C3 microcontroller with WS2812B LEDs inside a 3D-printed cloud) running our open-source firmware. The app talks to the lamp over Bluetooth Low Energy only. Without a lamp nearby, the app shows "Searching" and the controls stay disabled.

Demo video of the app with a real lamp (connect, power, brightness, colors, effects, sleep timer, firmware update): <VIDEO LINK>

Firmware updates: the app downloads firmware releases from the project's public GitHub repository (github.com/eimerreis/cloud-lamp) and sends them to the lamp over Bluetooth. This only updates the lamp's microcontroller; the app itself does not download or run code.

The app collects no data, has no accounts and no third-party SDKs. Source code: https://github.com/eimerreis/cloud-lamp
```
