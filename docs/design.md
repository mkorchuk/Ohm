# Ohm: design

_Last updated: 2026-12-23_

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
| Safe shutdown (phase 2) | A .NET 10 Windows Service plus a tray app, reached over Tailscale HTTPS (`tailscale serve`), graceful shutdown only |

## Approaches considered

- **A. SwiftUI app → Tuya cloud API directly (chosen).** This has the fewest moving parts. Schedules live on the plug through Tuya, so they run even when the phone is off. The trade-offs:
  - The API keys are stored in the app's Keychain.
  - The free Tuya developer plan needs a free renewal about every 6 months.
- **B. App + own server (e.g. a Cloudflare Worker) in front of Tuya.** This keeps the keys off the device, but it's more to deploy and maintain for a personal app.
- **C. Home Assistant hub.** It's powerful, but it needs a machine running 24/7 at home, which is overkill for one plug. _(Reconsidered 2026-12-23: a mini PC will run at home anyway, so Home Assistant is now the planned route. See "Planned" below.)_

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
- **Credentials** (Access ID, Access Secret, data center) are entered once, on the "Connect Tuya" setup screen that the home screen offers while Ohm has none. "Connect" checks them with Tuya before saving, so wrong keys never reach the Keychain. They're stored in the Keychain with iCloud sync, so the iPhone and the Mac share them.
  - Settings shows only the connection status and data center. Tapping it asks for Face ID, Touch ID or the device passcode (every time), then opens the Tuya account page: masked Access ID, Test Connection, Replace Keys and Forget Credentials. A device with no passcode at all (like a fresh simulator) is let through.
- **Live state** comes from polling the plug's status every 10 s while a device screen is visible (30 s on the home screen). Polling stops in the background and backs off after errors, because Tuya's trial plan caps API calls. A monthly call budget per device (Settings → Tuya API calls) slows polling further if usage runs ahead, and pauses it near the limit.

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

## Safe PC shutdown (phase 2, built 2026-12-14)

Setup: [setup/03-pc-helper-and-tailscale.md](setup/03-pc-helper-and-tailscale.md). Code: `WindowsHelper/`, `OhmKit/Sources/OhmKit/PCHelper/`.

- **Windows helper (`WindowsHelper/`, .NET 10):**
  - **A Windows Service** does the shutdown. It's a service rather than a tray app because after the BIOS powers the PC on, Windows sits at the login screen, where a tray app wouldn't be running yet.
  - **A small tray app** shows the service status and a pairing QR code.
  - The service listens on `127.0.0.1:47123` only. **Tailscale** (a free private network across the iPhone, Mac and PC) publishes it with `tailscale serve` as `https://<pc>.<tailnet>.ts.net`, with a real certificate. No ports are opened to the internet, the LAN can't reach it, and the app needs no ATS exception.
  - A bearer token (32 random bytes) authenticates each request.
  - **API:** `GET /v1/status` and `POST /v1/shutdown`. A repeated shutdown request doesn't start a second one. A dry-run mode only logs.
- **Graceful only:** the helper runs `shutdown.exe /s /t 0`, never `/f`. Any `/t` above 0 implies `/f`, so the timeout stays 0. If an app with unsaved work blocks the shutdown, the PC keeps drawing load and the plug stays on.
- **Turn PC off** (`SafeShutdown` in OhmKit):
  1. Read the plug. If it's already in standby (under 15 W), go straight to step 5.
  2. Check that the helper answers.
  3. Ask Windows to shut down.
  4. Poll the plug every 5 s, for up to 3 min, until 2 readings in a row show standby.
  5. Re-read the plug, and switch it off only if that fresh reading still shows standby.
  6. If any step fails, times out or is cancelled, the plug is **never** cut. It's offered next to "Cut Power Anyway" wherever a running PC's plug can be switched off: the plug screen, the home screen and the Mac menu bar.
- **Turn PC on:** the app switches the plug on. For the PC to start on its own, its BIOS must have **Restore on AC power loss = Power On**. The PC Helper screen explains this, and the app shows it once after the first "on" with a helper linked.
- **Pairing:** the tray shows a QR code for `ohm://pair-helper?url=…&token=…`. Ohm opens it and asks which plug powers the PC. Links are stored per plug in the synced Keychain.

## Planned: without Smart Life and Tuya (approved 2026-12-20, revised 2026-12-23, hardware running since 2026-12-30, app not built)

The rest of this document describes Ohm as it is now. The approved next step is to drop the Tuya cloud:

- A Shelly Plug M Gen3 replaces the Tuya plug. Schedules run on the plug.
- A mini PC at home (OptiPlex 7060 Micro with Proxmox) runs Home Assistant, which controls the plug and records its history. It has room for other services.
- Ohm talks to Home Assistant over Tailscale and still draws all the charts, with a new year view. The PC helper doesn't change.
- Setting up new plugs inside Ohm, over Bluetooth, comes last.
- The Tuya code stays until the new route is proven, then goes.

Plan, open risks and sources: [tuya-free-plan.md](tuya-free-plan.md). Hardware setup: [setup/04-mini-pc-home-assistant.md](setup/04-mini-pc-home-assistant.md).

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
     - **Power curve and average:** the plug reports `cur_power` only when the draw changes, so each report holds until the next one. The curve is drawn from 5-minute time-weighted slots of those held values (`UsageHistory.powerSeries`), so a quiet stretch such as 0 W overnight shows as flat, not as a line drawn across the gap. "avg W on" is time-weighted over only the time the PC was on (15 W or more, the same rule as "PC on"), so hours with it off don't pull it down.
     - **Scrubbing:** sliding a finger sideways along a chart reads it. On the energy bars the selection follows the finger, the header shows that hour's or day's kWh, and the bar stays selected after lifting (tap it again to clear). On the power curve a line and dot follow the finger, the card header shows "time · W", and both clear on lift. Only a sideways start scrubs, so a vertical swipe on a chart still scrolls the page.
   - **Timer** is the plug's own countdown (`countdown_1`). When it hits zero the plug flips its switch. Starting an "off" countdown while the PC runs asks first, like the power button.
7. **Mac menu-bar item** (built 2026-12-12):
   - The label shows a bolt and the combined watts. The popover shows the total, each device with its switch, state and "kWh today", plus Open Ohm and Quit.
   - Switching off a running PC asks first, inline in the popover.
   - **Refresh rate:** the label refreshes every 5 min while the popover is closed (to spare the Tuya quota), and every 15 s while it's open.
   - **Windows:** on the Mac the main window is a single `Window`, so Open Ohm brings it back instead of adding another; closing it leaves the app running in the menu bar.
8. **Phase 2** (built 2026-12-14): the Windows helper, Tailscale and the safe "Turn PC off" flow. See "Safe PC shutdown" above.

## Verification

- **Unit tests:**
  - `swift test` on `OhmKit`: signing, token refresh, decoding of real status payloads, and every path of `SafeShutdown`.
  - `dotnet test` in `WindowsHelper/`: token checks, the API and config handling.
- **Mac:** toggle the real plug, then confirm the PC powers on, the watts update, and Smart Life shows the same state.
- **iPhone:** run the same flows, including on mobile data with Wi-Fi off.
- **Schedules:** create a timer 2 minutes ahead, close the app and confirm the plug switches.
- **Phase 2:** "Turn PC off" should shut Windows down cleanly, then the watts drop, then the plug switches off. With the helper stopped, or in dry-run mode, the plug must not be cut. The steps are in the [setup guide](setup/03-pc-helper-and-tailscale.md#5-test-it).
