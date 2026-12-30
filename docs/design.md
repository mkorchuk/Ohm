# Ohm: design

_Last updated: 2026-12-30_

## Why

A smart plug powers the PC. The goal is **Ohm**, a custom app with a better design and smooth animations than the vendor apps, built so more smart devices can be added later.

The first version used a Tuya plug through Tuya's cloud. Since 2026-12-30 Ohm uses Shelly plugs through Home Assistant at home, with no vendor cloud. Why and how that was decided: [tuya-free-plan.md](tuya-free-plan.md).

## Decisions

| Topic | Decision |
|---|---|
| Name | **Ohm** (personal use for now; the Ω symbol is the icon and design motif) |
| Platforms | iPhone + Mac (one SwiftUI multiplatform app) |
| Reach | Works from anywhere, through Tailscale to Home Assistant at home |
| v1 features | On/off, schedules and timers, power stats (the plug measures watts), safe PC shutdown (phase 2) |
| Architecture | The app talks to Home Assistant's REST API. Home Assistant runs on a mini PC at home and talks to the plug on the home network |
| PC | Windows |
| Apple account | Paid Apple Developer account (to be bought) |
| Safe shutdown (phase 2) | A .NET 10 Windows Service plus a tray app, reached over Tailscale HTTPS (`tailscale serve`), graceful shutdown only |

## How the app talks to the plug

- **One route for everything about the plug:** Home Assistant's `shelly.command` action, which runs the plug's own methods (`Switch.GetStatus`, `Switch.Set`, `Schedule.*`).
  - Every reading comes from the plug at that moment. Home Assistant's stored watts can be old, and safe shutdown must never act on an old value.
  - An unreachable plug returns an error. Home Assistant's normal `switch.turn_off` action would be ignored without one.
- **Finding plugs:** the REST API has no device list, so `POST /api/template` returns the Shelly plugs and their sensors.
- **History:** `recorder.get_statistics`. Home Assistant records; Ohm draws.
- **Connection** (address and access token) is entered once, on a Mac. "Connect" tests it before saving, so a wrong token never reaches the Keychain. It's stored with iCloud sync, so the iPhone and the Mac share it. The iPhone waits for it on the "Connect Your Home" screen and keeps the fields behind "Enter manually". The list of plugs isn't synced: each device has its own.
  - The token needs an administrator, because these actions do. It can control all of Home Assistant, so it should belong to a separate "Ohm" user.
  - Settings shows only the status. Tapping it asks for Face ID, Touch ID or the device passcode (every time), then opens the connection page: a fresh check, the address and masked token under "Connection info", and Disconnect. A device with no passcode at all (like a fresh simulator) is let through.
- **Live state** comes from polling: every 3 s on a plug's screen, every 10 s on the home screen. Polling stops in the background and backs off after errors. A plug that couldn't be read shows no old values.
- **If the mini PC is down,** Ohm can't control the plug. Its button and its schedules still work.

## App structure

- **Project:** `Ohm`, an Xcode multiplatform project generated with **XcodeGen** (bundle ID `com.<yourname>.ohm`), so the project file stays readable.
- **`OhmKit`:** a local Swift package that holds all the logic and is unit-tested:
  - `HomeAssistantClient` and `ShellyPlug`: requests and the plug's commands.
  - `SmartDevice`: a model with capabilities (`switchable`, `metering`, `countdown`). New device types become additions, not rewrites.
  - `SafeShutdown`, `PlugSchedule`, `UsageHistory` and `PlugSetup`.
- **"Add device":** pick a plug Home Assistant already knows, or set up a new one over Bluetooth.
- **"Powers a PC":** set per plug. Only those plugs show PC states, warn before cutting power and offer the safe shutdown.
- **Screens:**
  - A home grid of device cards.
  - Plug detail: an animated power control, live watts, today's kWh and a history chart (Swift Charts).
  - Schedules and timers.
  - Settings: the home's connection, a page per device (name, "Powers a PC", the PC link, the plug's password, Remove) and the appearance.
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
- **Settings** uses the same cards as the plug screen (`CardPage`). Appearance is chosen from three small pictures of the home screen.
- **Font:** the system font stands in for the mockup's Space Grotesk for now.
- **Haptics:** on power toggles.

### Warnings and wording

Ohm is written for anyone at home, not for the person who set it up.

- **One sentence, one action.** A warning says what's wrong in plain words ("Can't reach your home") and offers "Try Again" where that helps. The cause (Home Assistant, Tailscale, tokens, error codes) shows only after tapping **Details**.
- **Words:** "your home" and "your PC". Home Assistant, Tailscale and tokens are named only in setup and in Details.
- **Always in view:** that the plug was left on after a failed shutdown, and that a running PC would lose power. These are never behind Details.
- **Before cutting a running PC's power,** every screen asks with the same words: "Your PC is still on". It's an alert, because iOS leaves "Cancel" out of a confirmation dialog.
- **Color:** amber on a soft tile (`warning`, `warningSoft`), with the text in the normal color. Only one-line cautions are amber themselves.
- **Fields that come from a computer** are hidden on iPhone: the PC link comes from the PC's QR code, and the home's connection from the Mac through iCloud. Both keep "Enter manually".

### App icon

- **Chosen: A · Omega** (2026-12-14): a heavy geometric Ω, white on an electric-blue gradient (`#5C7FFF` → `#2F5BFF`). The five concepts are in `docs/logo/concepts.html`.
- **Format:** an Icon Composer icon, `App/AppIcon.icon`, shared by iPhone and Mac. It holds one glass layer (`Assets/Omega.svg`, drawn on a 100-unit grid scaled to 1024 pt) over the gradient fill in `icon.json`.
  - **Dark:** the fill turns to the dark ground (`#1D212B` → `#0B0D11`) and the Ω to `#6E8BFF`.
  - **Tinted and clear:** the system derives these.
  - Edit it in Icon Composer (Xcode → Open Developer Tool), or edit `icon.json` and the SVG by hand.
- **Menu bar:** the same Ω as a template image, `OhmMark` in `Assets.xcassets`, with a heavier stroke so it holds up at 16–18 pt.

## Safe PC shutdown (phase 2, built 2026-12-14)

Setup: [setup/02-pc-helper-and-tailscale.md](setup/02-pc-helper-and-tailscale.md). Code: `WindowsHelper/`, `OhmKit/Sources/OhmKit/PCHelper/`.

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
- **Switching off without the helper:** Ohm reads the plug right before, whatever the screen shows. If the PC may be running, or the wattage is unknown, it asks first. If the plug can't be read, nothing is switched. Turning on a schedule that switches a PC's plug off asks too.
- **Turn PC on:** the app switches the plug on. For the PC to start on its own, its BIOS must have **Restore on AC power loss = Power On**. The "Your PC" screen explains this, and the app shows it once after the first "on" with a helper linked.
- **Pairing:** the tray shows a QR code for `ohm://pair-helper?url=…&token=…`. Ohm opens it and asks which plug powers the PC. Links are stored per plug in the synced Keychain.

## Setting up a new plug

"Set Up a New Plug" in Add Device takes a factory-new Shelly plug from its box to the home screen, with no Shelly app or account. It runs on an iPhone or Mac near the plug, over Bluetooth.

1. **Find it.** Only plugs in setup mode can be chosen. A new plug allows setup for 15 minutes after it gets power. Plugs already in Ohm aren't listed, so setup can't touch the one the PC runs on.
2. **Choose the Wi-Fi** from the networks the plug itself can see, then a name and a password for the plug. Ohm suggests a strong one.
3. **Prepare the plug:** name, time zone, Shelly cloud off, and "restore the last state" after a power cut.
4. **Join the Wi-Fi.** A wrong password leads back to step 2.
5. **Set the password.** Ohm saves it in the Keychain first, so it can't get lost. It can be viewed after Face ID.
6. **Add it to Home Assistant** with that address and password.
7. **Close the setup access:** the plug's own Wi-Fi network and its Bluetooth control are turned off.

The password comes before Home Assistant on purpose, so the plug is never open to others on the home network once it's in use. Every step can be retried without repeating the finished ones, and nothing in the setup switches the plug.

## Goals, non-goals, anti-goals

- **Goals:** a fast, good-looking control for the PC plug on iPhone and Mac that works from anywhere, with a structure that's ready for more devices.
- **Non-goals for v1:**
  - Android or web.
  - Our own server software (Home Assistant does that job).
  - Widgets and a Control Center toggle (planned for v1.1).
- **Anti-goals:**
  - Cutting power to a PC that's still running.
  - Committing API keys to the source.

## Schedules and timer

- **Schedules are stored on the plug**, which runs them itself in its own time zone. They work with the phone, the mini PC and the internet off. A plug holds at most 20.
- **Once or weekly.** The plug has no "run once", so a one-time schedule names its full date. It stays in the list as "Done" after it ran.
- **Anything else on the plug** (made outside Ohm, such as at sunset) is counted but never changed or deleted.
- **Ohm checks before it changes.** It reads the plug's list again before every change and refuses if the schedule isn't the one on screen.
- **The timer** is the plug's own countdown, which flips the switch at the end. Starting one also sets the switch, so Ohm sends back the state the plug reports at that moment, never a remembered one. If the plug was switched in the meantime, the timer isn't started.

## Usage charts

- **Day, Week, Month and Year**, with arrows to earlier periods. They follow the calendar in the home's time zone, including clock changes. Selecting a bar shows its value, and "Open December" leads to that month.
- **Home Assistant records, Ohm draws.** Home Assistant keeps hourly values for good and 5-minute values for 10 days.
- **What Ohm keeps on the device:** hourly energy for good, plus a small summary per day (average while on, peak, time on), because those need the 5-minute values.
- **A past day's power curve** loads when it's opened: 5-minute values while they exist, hourly averages after that.
- **Unknown isn't zero.** Time without data shows as a gap, and a figure that isn't known shows "–". If the power figures cover only part of a period, a note says so.

## Mac menu bar

The Ω in the menu bar shows the current watts. Its popover has the plugs with their switches and today's energy, and offers the same safe shutdown as the app.

## Verification

- **Unit tests:**
  - `swift test` on `OhmKit`: requests and errors, schedules, chart totals, plug setup, and every path of `SafeShutdown`.
  - `dotnet test` in `WindowsHelper/`: token checks, the API and config handling.
- **Live, read-only:** `OHM_LIVE=1 swift test --filter LiveHomeAssistantTests`.
- **With a lamp on the plug:** on/off, a schedule 2 minutes ahead with the app closed, and starting and cancelling a timer.
- **iPhone:** run the same flows on mobile data with Wi-Fi off.
- **Safe shutdown:** "Shut Down PC" should shut Windows down cleanly, then the watts drop, then the plug switches off. With the helper stopped, or in dry-run mode, the plug must not be cut. The steps are in the [setup guide](setup/02-pc-helper-and-tailscale.md#5-test-it).
