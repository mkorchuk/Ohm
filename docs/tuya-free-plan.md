# Ohm without Smart Life and the Tuya cloud: plan

_Approved 2026-12-20, revised 2026-12-23 (the mini PC is now a 7060, already bought). Status: **phase 0 in progress**; no app code yet. Since 2026-12-30 the mini PC, Home Assistant, Tailscale, backups and the plug (with a lamp) are running. The open checks are listed in [the setup guide](setup/04-mini-pc-home-assistant.md#8-checks-before-any-app-work). The rest of this plan still relies on documentation and user reports._

**What changed on 2026-12-23:** a mini PC running Home Assistant replaces the MikroTik with a USB stick, and Tailscale stays instead of WireGuard. The plug is the same model, and it's ordered.

## Why

Today a plug is paired in Smart Life, and Ohm controls it through Tuya's cloud. The goal is to pair devices **inside Ohm** and use **no Tuya service**, while keeping these four features:

- control away from home;
- schedules that run with the phone off;
- energy history, including month and year, in Ohm's own charts;
- safe PC shutdown.

No reliable way was found to pair a plug on Tuya's own firmware without Tuya's cloud. So the plug is replaced, and an always-on machine at home takes over the cloud's jobs.

## Decisions

| Topic | Decision | Why, and what was rejected |
|---|---|---|
| Plug | Shelly Plug M Gen3 (ordered) | Local control with no vendor app or account, and schedules on the plug. Reflashing the Tuya plug works only on unpatched chips and is irreversible. |
| Home box | Dell OptiPlex 7060 Micro, used (bought): i5-8500T, 16 GB RAM, 256 GB SSD | Newer and faster than the 5050 first planned. Enough memory and storage for years of history and other services. The MikroTik had 64 MB of RAM and no reports of this use. |
| System | Proxmox VE, replacing the preinstalled Windows | Runs Home Assistant and later services side by side, each separate. |
| Smart-home software | Home Assistant OS in a virtual machine | Supports Shelly and many other brands, and records history. An own server was the alternative: smaller, but every new brand would need its own code. |
| Charts | Ohm draws all of them | Home Assistant only stores the data. |
| Remote access | Tailscale | Already used for the PC helper, so the helper doesn't change. It was dropped earlier only because the MikroTik can't run it. |
| If the mini PC is down | Ohm can't control the plug | Simpler than a second, direct connection. The plug's button still works, and its schedules should too (phase 0 checks this). |
| New plugs | Set up inside Ohm, built last | Until then, set up in Home Assistant and picked in Ohm. |
| Tuya code | Keep until the new route is proven, then remove | The PC plug keeps working during the move. |

## Target design

```
iPhone / Mac ──Tailscale (HTTPS)──┬─▶ Home Assistant (VM on the mini PC) ──home network──▶ Shelly plug
                                  └─▶ Ohm Helper on the Windows PC (unchanged)
```

| Job | How | Home Assistant call |
|---|---|---|
| Live watts, on/off state | Ohm polls through the existing `.livePolling` | `GET /api/states/<entity>` |
| Switch on/off | Home Assistant's switch | `POST /api/services/switch/turn_on` or `turn_off` |
| Schedules (max 20), countdown | Stored on the plug, sent through Home Assistant | `shelly.command` with `Schedule.*`, or `Switch.Set` with `toggle_after` |
| Safe-shutdown readings | Read from the plug itself, never a stored value | `shelly.command` with `Switch.GetStatus` |
| Charts | Hourly and 5-minute statistics | `recorder.get_statistics` |

These are all plain HTTPS requests, so `HTTPTransport` and `MockTransport` are reused. Ohm needs no WebSocket connection, no Shelly login code and no network-security exceptions.

### Charts and history

| View | Data | Available for |
|---|---|---|
| Any day: kWh per hour | Hourly energy | Always. Home Assistant never deletes hourly statistics |
| Any day: power curve | 5-minute averages | The recorder's retention: 10 days by default, target 400. Older days show hourly averages |
| Week, month | Hourly energy, added up per day by Ohm | Always |
| Year (new) | Monthly energy, 12 bars | Always |
| Average while on, time on | Calculated from 5-minute averages (15 W or more). Ohm saves a small daily summary | From the first day recorded, if Ohm is opened at least once per retention period |

- History starts on the day the plug is added to Home Assistant.
- Energy history Ohm already saved from Tuya (up to 400 days) stays in Ohm and appears before the new data. Ohm must stop pruning it after 400 days.
- The plug's energy counter can reset. Home Assistant handles that in the `change` value, so Ohm uses `change` and never the raw counter.

### Room for other services

Proxmox runs several separate systems on one machine, so later additions (file storage, ad blocking, media, own projects) don't touch Home Assistant.

- **One service, one container or VM.** Nothing extra goes inside the Home Assistant VM or on Proxmox itself. Each can then be updated, restarted, backed up or deleted alone.
- **Home Assistant comes first.** It starts first after a power cut, and the others get memory and CPU limits.
- **Memory is the main limit.** Proxmox needs about 2 GB and Home Assistant 4 GB, so 16 GB leaves about 10 GB. The 7060 Micro officially takes up to 32 GB in 2 slots.
- **Storage is the next limit.** After Proxmox and a 64 GB disk for Home Assistant, about 75 GB of the 256 GB SSD is left. The SSD is in the M.2 slot and the 2.5-inch bay is free, so a second drive fits.
- **The SSD that came with it is worn out** (it fails its own health check) and must be replaced before the PC moves to the new plug.
- **Restarting or breaking Proxmox stops everything,** Ohm included, so don't experiment on it.

None of these services are part of this plan; it only leaves room for them.

### Safety rules
- `SafeShutdown` logic does not change; only the functions passed into it do. `SafeShutdownTests` must stay green.
- Home Assistant's stored watts can be old, because the plug decides when to send an update. Safe shutdown and countdowns always read the plug directly first.
- A countdown re-sends the current on/off state. A stale value could cut the PC's power.
- A plug that is "unavailable" counts as a failed reading, so the power stays on.
- The Windows PC is never plugged in while setting up the plug, updating its firmware or testing the relay. Use a lamp.
- The mini PC is never powered through a smart plug that Ohm controls.

## Phases

Each phase is usable on its own. Tuya keeps running the PC until phase 5.

### 0. Buy, install and prove (no app code)

Follow [setup/04-mini-pc-home-assistant.md](setup/04-mini-pc-home-assistant.md). Continue only when these checks pass:

| Check | If it fails |
|---|---|
| After pulling the mini PC's power, Proxmox, Home Assistant and Tailscale all come back by themselves | Recheck the BIOS and the VM's autostart |
| The network stays up for 7 days (this Intel chip has known hangs under Proxmox) | Turn off its `tso` and `gso` features permanently |
| Home Assistant works with the plug's password on current firmware | Update both. As a last resort, no password, with the plug on a separate Wi-Fi network |
| `shelly.command` returns fresh watts, and can add, list and delete a schedule | Use Home Assistant automations for schedules. Safe shutdown needs another way to get a fresh reading before it can move |
| Plug schedules run with the mini PC off, with internet off, and after a power cut | Run a time server on the Proxmox host and point the plug to it |
| The relay stays on through a plug reboot and firmware update (lamp) | Update only with the PC off |
| Database size after 7 days, scaled to 400 days, fits the disk and the backups | Shorter retention |
| Home Assistant opens on mobile data, and at home with internet off | Mobile data must work. If it fails at home without internet, note it as a limit |

### 1. Automatic build checks
- `.github/workflows/ci.yml`: on `xcode-27`, run `swift test`, `xcodegen generate`, and iOS Simulator + macOS builds; on `windows-latest`, run `dotnet test`. Free for public repos. No secrets, no live tests.
- It runs only after a push, which happens only when the owner asks for it.

### 2. Make Ohm independent of the device brand (no behaviour change)
- New `OhmKit/Sources/OhmKit/Devices/DeviceService.swift`: a small base protocol (identity, online, read state) plus one protocol per ability: switching, countdown, schedules, history. A device adopts only what it can do, matching the existing `DeviceCapability`. `TuyaDeviceService` wraps the existing `TuyaClient`.
- Screens keep choosing what to show from capabilities, never from brand or model.
- `SmartDevice` gets a `connection` field (`.tuya` / `.homeAssistant`). Saved devices without it load as `.tuya`.
- `AppModel`, `PlugModel` and `UsageModel` use these services instead of `TuyaClient`. `isConfigured` no longer requires Tuya keys.
- The call budget applies to Tuya only. Polling still goes through `.livePolling`, with shorter intervals for Home Assistant devices.

### 3. Home Assistant in Ohm
- New `OhmKit/Sources/OhmKit/HomeAssistant/`:
  - `HomeAssistantConfig`: an `https` address and a token, with the same rules as `PCHelperConfig`.
  - `HomeAssistantClient` (actor): states, actions, statistics and errors over `HTTPTransport`.
  - `HomeAssistantDeviceService`: maps the plug to `PlugReading`, and `PlugSchedule` to the plug's cron format (one-off schedules use its year field).
- **Connect screen,** modelled on `TuyaAccountViews.swift`: address and token, tested before saving, stored with `KeychainItem`, and shown again only after `OwnerAuthentication.unlock`.
- `AddDeviceView` lists the Shelly plugs Home Assistant knows. An optional **Replaces existing plug** carries over history and the PC helper link.
- `AppModel.turnPCOff` gets its plug functions from the device's service.
- `Secrets.local.example.json` gets blank `haURL` and `haToken`. The pre-push check in `CLAUDE.md` must cover both.
- Tests use `MockTransport` and made-up IDs.

### 4. Charts
- `UsageModel` loads statistics and feeds the existing `UsageHistory.merge`. Recording gaps show as gaps instead of holding the last value.
- `UsageView`: add **Year** (12 monthly bars; tap one to open that month), and back/forward arrows on every range. A past day shows its power curve.
- Month and year tiles (average, peak, time on) use the daily summaries. Today's Month view calculates them from at most 14 days of power data, so they are incomplete.
- Tests: month and year totals across daylight-saving changes, counter resets and gaps, and the join between old Tuya data and new data.

### 5. Switch over, then remove Tuya
1. Run the new plug with a lamp for a week, then move the PC to it with the helper in dry-run mode, then for real.
2. After two weeks without problems, delete `OhmKit/Sources/OhmKit/Tuya/` (move `HTTPTransport.swift` out first), `TuyaAccountViews.swift`, the call budget, Tuya keys and setup guides 01-02. Tailscale stays. Update `CLAUDE.md`, `README.md` and `design.md`.

### 6. Set up new plugs inside Ohm
- Flow: find the plug over Bluetooth → enter the Wi-Fi password (iOS won't reveal it) → set a new plug password → the plug joins → Ohm adds it to Home Assistant → apply settings → name it.
- **Order matters:** set the password over Bluetooth, before adding the plug to Home Assistant. Changing it later breaks Home Assistant's login.
- Ohm adds the plug with Home Assistant's setup API (`/api/config/config_entries/flow`). This API isn't in Home Assistant's REST documentation, so expect changes.
- Settings sent afterwards through `shelly.command`: Shelly cloud off, `initial_state: restore_last`, time zone.
- The steps live in OhmKit as testable logic, separate from Bluetooth.
- `project.yml`: `NSBluetoothAlwaysUsageDescription` and the Mac Bluetooth entitlement.

## Adding more devices later

| Device | Works with this design? | Extra work in Ohm |
|---|---|---|
| More Shelly plugs of this generation | Yes | None: set it up, then add it |
| Other devices Home Assistant supports | Yes | Controls for new abilities (e.g. brightness, temperature). Countdown and schedules need Home Assistant automations, because `shelly.command` is Shelly only |
| Matter devices | Probably, through Home Assistant | Not researched |
| Tuya / Smart Life devices | Only through Tuya's cloud | Home Assistant's Tuya integration needs a Smart Life account, so avoid buying these |

None of these are built in this plan; phase 2 makes room for them.

## Verification

| Where | What |
|---|---|
| Real hardware | Phase 0 checks |
| Mac | `swift test`, iOS and macOS builds, the app in the simulator (never tap the real plug's power button) |
| Real iPhone and Mac only | Bluetooth setup, Tailscale on mobile data, charts |

**Final test with the real PC:** on mobile data, read the watts, open the month and year charts, shut the PC down (Windows closes, watts drop, then the plug switches off), and switch it back on. Repeat with the helper stopped, and with Tailscale dropped halfway: the plug must stay on. Then block Tuya's servers and confirm everything still works.

## Known weak points
- **One machine does everything.** If the mini PC dies, Ohm and every other service on it stop until they're restored from backup.
- **The access token is powerful.** `shelly.command`, statistics and device setup all need an administrator token, which can control all of Home Assistant. Use a separate "Ohm" user, so it can be revoked on its own.
- **Tailscale must be on,** even at home.
- **More to maintain:** Proxmox, Home Assistant, Tailscale and the plug's firmware. Read Home Assistant's Shelly notes before updating.
- **Password problems on firmware 2.x.** Users reported failed logins between Home Assistant and password-protected Shelly plugs. Later versions fixed some of them; phase 0 checks this. It works with plug firmware 2.2.2 and Home Assistant 2026.12.4.
- **Power use:** a reviewer expected 9-12 W idle for a 7060 Micro with a 35 W processor like this one, roughly 80-105 kWh a year. That's an estimate: the version they measured, with a 65 W processor, used just over 18 W.
- Shelly is still a vendor: a takeover bid was reported in September 2026. Update firmware deliberately.

## Technical notes for the build

**Home Assistant**
- **Login:** `Authorization: Bearer <token>`. A long-lived token lasts 10 years.
- **Statistics:** `POST /api/services/recorder/get_statistics?return_response`, administrator only.
  - Send `start_time`, `end_time`, `statistic_ids`, `period` (`5minute`, `hour`, `day`, `week`, `month`, `year`) and `types` (`change` for energy; `mean` and `max` for power).
  - Results are under `service_response.statistics.<entity>`, with UTC dates. Entities without data are left out.
- **`shelly.command`:** needs `device_id` and `command`, with optional `params`; administrator only. It refuses factory and Wi-Fi resets. Use `?return_response` to get the plug's answer.
- **Finding plugs:** the REST API doesn't list devices. `POST /api/template` (administrator only) can return the Shelly devices and their entities as JSON.
- **Sensors:** power (W) and energy (Wh, suggested kWh) are on by default. Voltage and current are off and must be enabled for Ohm to show them.
- **Time zone:** set Home Assistant's correctly, or day and month totals won't line up with Ohm's.

**Shelly**
- **Readings:** `Switch.GetStatus` gives `output`, `apower` (W) and `aenergy.total` (Wh).
- **Countdown:** `Switch.Set` with `on` = the current state and `toggle_after` = seconds. `timer_started_at` and `timer_duration` say when it ends. How to cancel one without switching isn't documented clearly; test it with a lamp.
- **Schedules:** cron with seconds and an optional year, in the plug's own time zone. At most 20 schedules.
- **After a power cut** the plug has no time until it syncs with its time server (`sntp.server`).
- **Password:** `Shelly.SetAuth` takes `ha1 = SHA256(admin:<device id>:<password>)`.

**Setup over Bluetooth**
- The window is 15 minutes after power-up, and only until the plug first joins Wi-Fi (plus 5 minutes). After that it needs a factory reset. Inside the window no Bluetooth pairing is needed.

| Characteristic | UUID |
|---|---|
| Service | `5f6d4f53-5f52-5043-5f53-56435f49445f` |
| Data | `5f6d4f53-5f52-5043-5f64-6174615f5f5f` |
| TX control | `5f6d4f53-5f52-5043-5f74-785f63746c5f` |
| RX control | `5f6d4f53-5f52-5043-5f72-785f63746c5f` |

- **To send:** write the length to TX control as 4 big-endian bytes, then the JSON to Data. **To receive:** read the length from RX control, then read Data in chunks.
- `WiFi.SetConfig` sets the Wi-Fi.

## Still unknown

- How often the plug sends its watts. User reports range from every second to every 30-60 seconds.
- How large the database gets, and so how long 5-minute data can be kept.
- Whether the plug's relay holds during a firmware update.
- Which firmware new plugs ship with, and whether its schedules accept the year field.
- How much power this 7060 Micro uses, and whether its BIOS names match the setup guide.

## Sources

Read on 2026-12-20 and 2026-12-23.

- **Mini PC:** [7060 Micro review: specs](https://www.servethehome.com/dell-optiplex-7060-micro-tinyminimicro-at-65w-tdp-cpu-overview/2/), [power](https://www.servethehome.com/dell-optiplex-7060-micro-tinyminimicro-at-65w-tdp-cpu-overview/3/), [5050 Micro BIOS options](https://www.dell.com/support/manuals/en-us/optiplex-5050-micro/optiplex-5050-desktop-micro-owners-manual/system-setup-options?guid=guid-a935eac0-7338-4f49-9dbf-190f8d543af1&lang=en-us), [Intel network hang](https://forum.proxmox.com/threads/intel-nic-e1000e-hardware-unit-hang.106001/)
- **Proxmox:** [requirements](https://www.proxmox.com/en/products/proxmox-virtual-environment/requirements), [releases](https://pve.proxmox.com/wiki/Roadmap), [installation](https://pve.proxmox.com/pve-docs/chapter-pve-installation.html), [repositories](https://pve.proxmox.com/wiki/Package_Repositories), [backups](https://pve.proxmox.com/pve-docs/chapter-vzdump.html)
- **Home Assistant:** [on Proxmox](https://www.home-assistant.io/installation/proxmox/), [REST API](https://contributors.home-assistant.io/core/internals/rest-api/), [login](https://contributors.home-assistant.io/core/internals/auth-api/), [get_statistics](https://www.home-assistant.io/actions/recorder.get_statistics/), [statistics](https://contributors.home-assistant.io/data/reference/statistics/), [recorder](https://www.home-assistant.io/integrations/recorder/), [Shelly](https://www.home-assistant.io/integrations/shelly/), [`shelly.command` source](https://github.com/home-assistant/core/blob/master/homeassistant/components/shelly/services.py), [setup API source](https://github.com/home-assistant/core/blob/dev/homeassistant/components/config/config_entries.py), [Tuya](https://www.home-assistant.io/integrations/tuya/), [backups](https://www.home-assistant.io/common-tasks/general/backups/)
- **Tailscale:** [Home Assistant app](https://github.com/hassio-addons/addon-tailscale/blob/main/tailscale/DOCS.md), [Serve](https://tailscale.com/docs/features/tailscale-serve), [key expiry](https://tailscale.com/docs/features/access-control/key-expiry)
- **Shelly:** [Plug M Gen3](https://shelly-api-docs.shelly.cloud/gen2/Devices/Gen3/ShellyPlugMG3), [Bluetooth](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/BLE), [Bluetooth protocol](https://us.shelly.com/blogs/documentation/kbsa-communicating-with-shelly-devices-via-bluetoo), [setup window and time](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Sys), [Switch](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Switch), [Schedule](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Schedule), [login](https://shelly-api-docs.shelly.cloud/gen2/General/Authentication), [changelog](https://shelly-api-docs.shelly.cloud/gen2/changelog), [password problems with Home Assistant](https://community.home-assistant.io/t/cannot-add-shelly-plug-m-gen3-to-ha/982435), [update rate, user reports](https://community.shelly.cloud/topic/3190-reduce-update-frequency/), [takeover bid](https://therecursive.com/schneider-electric-makes-eur1-2-billion-offer-for-bulgarias-shelly-group)
- **Tuya plug:** [tuya-cloudcutter](https://github.com/tuya-cloudcutter/tuya-cloudcutter), [patched firmware](https://github.com/tuya-cloudcutter/tuya-cloudcutter/wiki/Known-Patched-Firmware)
- **Build checks:** [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [xcode-27 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
