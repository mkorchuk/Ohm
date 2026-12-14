# Ohm: design

_Last updated: 2026-12-11_

## Why

A Tuya-based "Wi-Fi Smart Plug" (EU, 16 A, 2.4 GHz) powers the PC and is paired in **Smart Life**. Smart Life works, but the goal is **Ohm**, a custom app with a better design and smooth animations, built so more smart devices can be added later. v1 covers this one plug.

## Decisions

| Topic | Decision |
|---|---|
| Name | **Ohm** (personal use for now; the Ω symbol is the icon and design motif) |
| Platforms | iPhone + Mac (one SwiftUI multiplatform app) |
| Reach | Works from anywhere, through the Tuya cloud API |
| v1 features | On/off, schedules and timers, power stats (the plug measures watts), safe PC shutdown (phase 2) |
| Architecture | The app talks to the Tuya cloud directly; there's no server of our own |
| PC | Windows |
| Apple account | Paid Apple Developer account (to be bought) |

## Approaches considered

- **A. SwiftUI app → Tuya cloud API directly (chosen).** This has the fewest moving parts. Schedules live on the plug through Tuya, so they run even when the phone is off. The trade-offs:
  - The API keys are stored in the app's Keychain.
  - The free Tuya developer plan needs a free renewal about every 6 months.
- **B. App + own server (e.g. a Cloudflare Worker) in front of Tuya.** This keeps the keys off the device, but it's more to deploy and maintain for a personal app.
- **C. Home Assistant hub.** It's powerful, but it needs a machine running 24/7 at home, which is overkill for one plug.

## How the app talks to the plug

- **One-time setup:** a Tuya Cloud project with your Smart Life account linked to it. See [setup/01-tuya-cloud-and-smart-life.md](setup/01-tuya-cloud-and-smart-life.md).
- **`TuyaClient` (Swift)** handles the token fetch (`GET /v1.0/token?grant_type=1`), HMAC-SHA256 request signing and token refresh.
- **Endpoints:**
  - List the devices in the linked account.
  - `GET /v1.0/devices/{id}/status`.
  - `POST /v1.0/devices/{id}/commands` with `switch_1` and `countdown_1`.
  - The cloud timer API for schedules.
  - The statistics API for daily kWh, if the project's services allow it.
- **Power data points:**
  - `cur_power` in units of 0.1 W.
  - `cur_voltage` and `cur_current`.
  - `add_ele` for energy.

  The codes and scales are read from the device's specification at runtime, not hard-coded.
- **Credentials** (Access ID, Access Secret, data center) are entered once in Settings. They're stored in the Keychain with iCloud sync, so the iPhone and the Mac share them.
- **Live state** comes from polling the plug's status every ~3 s while a device screen is visible.

## App structure

- **Project:** `Ohm`, an Xcode multiplatform project generated with **XcodeGen** (bundle ID `com.<yourname>.ohm`), so the project file stays readable.
- **`OhmKit`:** a local Swift package that holds all the logic and is unit-tested:
  - `TuyaClient`: signing, tokens and endpoints.
  - `SmartDevice`: a model with capabilities (`switchable`, `metering`, `schedulable`). New device types become additions, not rewrites.
  - `PlugController` and `ScheduleStore`.
- **"Add device":** you pick from the devices in the linked Smart Life account. New hardware is still paired in Smart Life first; pairing it inside our own app would need Tuya's paid app SDK.
- **Screens:**
  - A home grid of device cards.
  - Plug detail: an animated power control, live watts, today's kWh and a history chart (Swift Charts).
  - Schedules and timers.
  - Settings.
- **Mac:** the same app, plus a menu-bar item for one-click on/off.
- **PC awareness:** the watt reading tells you whether the PC is actually running or only powered (e.g. under ~5 W means off), not just whether the plug is on.

## Look and animations

**Chosen: C · Daylight** (2026-12-11). The three directions are on the [Ohm visual directions canvas](https://claude.ai/artifact/Eec7DN5iSkcKCvWtXW2h9Y).

- **Light theme:** ground `#F4F5F7`, white cards, ink `#0E1116`, secondary `#5B6472`, accent electric blue `#2F5BFF`.
- **Dark twin:** ground `#0B0D11`, cards `#171A21`, accent `#6E8BFF`. Both palettes are in `App/Theme/Palette.swift`.
- **Numbers lead:** the live wattage is set very large (104–120 pt), tightly tracked, and rolls as it changes.
- **Controls:**
  - Cards have a small switch.
  - The device screen has a full-width power capsule at the bottom, where the thumb can reach it.
  - Turning off a PC that's still running asks first.
- **Theme switching:**
  - A sun/moon button on Home toggles light and dark.
  - Settings → Appearance offers System, Light or Dark.
  - The switch is a **circular reveal**: the old theme is frozen in a snapshot, and a circle of the new theme grows from the tapped button (from the screen's top corner when changed in Settings) until it fills the window. It takes 0.75 s.
  - With Reduce Motion on, it crossfades instead.
- **Font:** the system font stands in for the mockup's Space Grotesk for now.
- **Haptics:** on power toggles.

### App icon

- **Chosen: A · Omega** (2026-12-14): a heavy geometric Ω, white on an electric-blue gradient (`#5C7FFF` → `#2F5BFF`). The five concepts are in `docs/logo/concepts.html`.
- **Format:** an Icon Composer icon, `App/AppIcon.icon`, shared by iPhone and Mac. It holds one glass layer (`Assets/Omega.svg`, drawn on a 100-unit grid scaled to 1024 pt) over the gradient fill in `icon.json`.
  - **Dark:** the fill turns to the dark ground (`#1D212B` → `#0B0D11`) and the Ω to `#6E8BFF`.
  - **Tinted and clear:** the system derives these.
  - Edit it in Icon Composer (Xcode → Open Developer Tool), or edit `icon.json` and the SVG by hand.
- **Menu bar:** the same Ω as a template image, `OhmMark` in `Assets.xcassets`, with a heavier stroke so it holds up at 16–18 pt.

## Safe PC shutdown (phase 2)

- **Windows helper:** a small .NET 8 tray app on the PC. It accepts a "shut down" command over **Tailscale**, a free private network across the iPhone, Mac and PC, so no ports are opened to the internet. A shared token authenticates each request.
- **Turn PC off:**
  1. The app sends the shutdown command to the helper.
  2. It waits until the plug's watts drop to idle.
  3. Only then does it switch the plug off.
  4. If any step fails, the plug is **never** cut while the PC is still drawing load.
- **Turn PC on:** the app switches the plug on. For the PC to start on its own, its BIOS must have **Restore on AC power loss = Power On**. The app will show this as a one-time setup note.

## Goals, non-goals, anti-goals

- **Goals:** a fast, good-looking control for the PC plug on iPhone and Mac that works from anywhere, with a structure that's ready for more devices.
- **Non-goals for v1:**
  - Pairing hardware in-app.
  - Android or web.
  - A server of our own.
  - Widgets and a Control Center toggle (planned for v1.1).
- **Anti-goals:**
  - Cutting power to a PC that's still running.
  - Committing API keys to the source.

## Build order

0. **Prerequisites:**
   - Install Xcode.
   - Follow the [Tuya setup guide](setup/01-tuya-cloud-and-smart-life.md), then [turn on the Device Timer API](setup/02-tuya-device-timer-service.md) for schedules.
   - Get the Apple Developer account.
   - Install XcodeGen (`brew install xcodegen`).
1. **Docs:** this design doc and the setup guide.
2. **`OhmKit` + `TuyaClient`, with tests.** The signing tests check against Tuya's documented example.
3. **App shell:** Settings (Keychain credentials) and the device list/add.
4. **Plug detail:** on/off, live watts and the PC-running indicator.
5. **Visual direction:** mockups, your pick, then the animation pass.
6. **Schedules and timers** (built 2026-12-11), then the stats chart.
   - **Schedules** are Tuya cloud timers (`/v2.0/cloud/timer/device/{id}`): a time, the days it repeats (or once), and on or off. Tuya runs them, so they fire with every device off.
   - **Stats chart** (built 2026-12-11):
     - **Source:** the device report logs (`/v2.0/cloud/thing/{id}/report-logs`). These work with the services we have; Tuya's statistics API (`/v1.0/devices/{id}/statistics/...`) is a separate, unsubscribed service.
     - **Data:** `cur_power` gives the power curve. `add_ele` is reported every ~30 min as the energy used since the previous report, and summing it gives kWh per hour or day.
     - **Caching:** Tuya keeps logs for a limited time, so the app caches them on-device and fetches only what's new.
   - **Timer** is the plug's own countdown (`countdown_1`). When it hits zero the plug flips its switch. Starting an "off" countdown while the PC runs asks first, like the power button.
7. **Mac menu-bar item** (built 2026-12-12):
   - The label shows a bolt and the combined watts. The popover shows the total, each device with its switch, state and "kWh today", plus Open Ohm and Quit.
   - Switching off a running PC asks first, inline in the popover.
   - **Refresh rate:** the label refreshes every 5 min while the popover is closed (to spare the Tuya quota), and every 5 s while it's open.
   - **Windows:** on the Mac the main window is a single `Window`, so Open Ohm brings it back instead of adding another; closing it leaves the app running in the menu bar.
8. **Phase 2:** the Windows helper, Tailscale and the safe "Turn PC off" flow.

## Verification

- **Unit tests:** `swift test` on `OhmKit`, covering signing, token refresh and decoding of real status payloads.
- **Mac:** toggle the real plug, then confirm the PC powers on, the watts update, and Smart Life shows the same state.
- **iPhone:** run the same flows, including on mobile data with Wi-Fi off.
- **Schedules:** create a timer 2 minutes ahead, close the app and confirm the plug switches.
- **Phase 2:** "Turn PC off" should shut Windows down cleanly, then the watts drop, then the plug switches off. With the helper stopped, the plug must not be cut.
