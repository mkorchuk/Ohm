# Ohm without Smart Life and the Tuya cloud: plan

_Approved 2026-12-20. Status: **not built**. Nothing here has been tested on hardware; it rests on documentation and user reports. Start with phase 0._

## Why

Today a plug is paired in Smart Life, and Ohm controls it through Tuya's cloud. The goal is to pair devices **inside Ohm** and use **no Tuya service**, while keeping these four features:

- control away from home;
- schedules that run with the phone off;
- energy history, including month and year;
- safe PC shutdown.

**This is possible, but not with the current plug as it is.** No reliable way was found to pair a plug on Tuya's own firmware without Tuya's cloud. So the plug is replaced, and things at home take over the cloud's jobs.

## Decisions

| Topic | Decision | Why, and what was rejected |
|---|---|---|
| Plug | Buy a Shelly Plug M Gen3 | Documented setup with no vendor app or account, a local API and schedules on the plug. Reflashing the Tuya plug works only on unpatched chips and is irreversible. Running it locally still needs Tuya once, for its encryption key. |
| Home box | The spare MikroTik hAP ac lite plus a USB stick | Already owned. A used mini PC is the fallback if phase 0 fails. |
| Remote access | WireGuard on the MikroTik | The home connection has a public IPv4 address, and Tailscale isn't available for this model. |
| Long history | On the home box, with a copy in Ohm | No extra program on the PC, which is off part of the time. |
| Tuya code | Keep until the new route is proven, then remove | The PC plug keeps working during the move. |

## Target design

```
iPhone / Mac ── at home: Wi-Fi ───────────────┬─▶ Shelly plug   (control, live watts, schedules)
      └─ away: WireGuard ─▶ main router       ├─▶ MikroTik+USB  (energy history)
            (one UDP port) ─▶ MikroTik ───────┘─▶ Windows PC    (Ohm Helper, safe shutdown)
```

| Job Tuya does now | Replacement |
|---|---|
| Pairing | Ohm sends the Wi-Fi details to the plug over Bluetooth |
| On/off, live watts | Ohm calls the plug's local API |
| Schedules, countdown | Stored on the plug (max 20 schedules) |
| Energy history | MikroTik reads the plug every minute and writes it to USB (~13 MB/year per plug), kept for years |
| Access away from home | WireGuard on the MikroTik |

**WireGuard replaces Tailscale.** An iPhone runs one VPN at a time, and safe shutdown must reach the plug and the PC together. So the PC helper also moves to the home network.

### Plug: Shelly Plug M Gen3 (about €13, 13 A / 3000 W)
Not the "Plug **PM** Gen3", which can't switch.
- **Pairing window:** Bluetooth setup works for 15 min after power-up, and only until the plug first joins Wi-Fi (plus 5 min). After that it needs a factory reset.
- **Settings Ohm applies:** password, cloud off, setup network off, `initial_state: restore_last`, time zone, time server = MikroTik.
- **HTTP or HTTPS:** depends on factory firmware, so Ohm supports both and pins the plug's certificate on first contact at home.

### History: day, week, month and year
| Data | Kept where | For how long | Used for |
|---|---|---|---|
| A reading every minute | USB stick, one file per day | Never deleted automatically | Power curve of any past day, downloaded when opened |
| Same, recent | Ohm | 14 days | Today's power curve, works offline |
| Hourly summary: kWh, peak W, average W while on, time on | USB stick (one ~30 KB file per month) and Ohm | Never deleted automatically | Week, month and year charts |

- The hourly files keep long views fast: a year is 12 small files, not 365 large ones.
- Ohm must not keep a year of minute readings itself (over 500,000 entries in one JSON file).
- The long history starts on the day recording starts. Energy history Ohm already saved from Tuya (up to 400 days) is converted to hourly kWh and kept. It has no peak or time-on figures for days whose power readings are gone.

### Safety rules
- `SafeShutdown` logic does not change; only the functions passed into it do. `SafeShutdownTests` must stay green.
- The PC is never plugged in while pairing, updating firmware or testing the relay. Use a lamp.
- A countdown re-sends the current on/off state, so Ohm reads the plug right before. A stale value could cut the PC's power.
- Schedules missed during a power cut are skipped, never caught up.

## Phases

Each phase is usable on its own. Tuya keeps running the PC until phase 6.

### 0. Prove the risky parts first (no app code)
Do this before anything else. Buy the plug and a small USB stick.

| Check | If it fails |
|---|---|
| RouterOS 7 is stable on the hAP ac lite; WireGuard connects from mobile data | Use a used mini PC with Tailscale (~€50-80) |
| `/tool fetch` can log in to the plug (SHA-256 digest; untested on firmware 2.x) | Put the plug on a separate MikroTik Wi-Fi network without a password, or use the mini PC |
| A 7-day recording has no gaps, and survives pulling the power. Also record 5 simulated devices to find the limit | Mini PC |
| Plug schedules run with internet off, and after a power cut | Revisit the time-server setup |
| Relay stays on through a plug reboot and firmware update (lamp) | Update only with the PC off |

All of this can be done from Windows. The app talks to the box through one small interface, so a mini PC would not mean redoing the app.

### 1. Build checks without a Mac
- `.github/workflows/ci.yml`: on `xcode-27`, run `swift test`, `xcodegen generate`, and iOS Simulator + macOS builds; on `windows-latest`, run `dotnet test`. Free for public repos. No secrets, no live tests.
- It runs only after a push, which happens only when the owner asks for it.

### 2. Make Ohm independent of the device brand (no behaviour change)
- New `OhmKit/Sources/OhmKit/Devices/DeviceService.swift`: a small base protocol (identity, online, read state) plus one protocol per ability: switching, metering, countdown, schedules, history. A device adopts only what it can do, matching the existing `DeviceCapability`. `TuyaDeviceService` wraps the existing `TuyaClient`.
- Screens keep choosing what to show from capabilities, never from brand or model.
- `SmartDevice` gets a `connection` field (`.tuya` / `.shelly`). Saved devices without it load as `.tuya`.
- `AppModel`, `PlugModel` and `UsageModel` use these services instead of `TuyaClient`. `isConfigured` no longer requires Tuya keys.
- The call budget applies to Tuya only. Polling still goes through `.livePolling`, with shorter intervals for local devices.

### 3. Shelly support in OhmKit
New `OhmKit/Sources/OhmKit/Shelly/`:
- `ShellyClient` (actor): local RPC over the existing `HTTPTransport`, with SHA-256 digest login.
- `ShellyDeviceService`: maps `Switch.GetStatus` to `PlugReading`, and `PlugSchedule` to the plug's cron format (one-off schedules use its year field).
- `ShellySetup`: the pairing steps as testable logic, separate from Bluetooth.
- `PinnedTrust`: certificate pinning, shared with the MikroTik and PC helper.
- Tests use `MockTransport` and made-up IDs. Digest values are computed outside Swift, as for Tuya signing.

### 4. Pairing inside Ohm
- `AddDeviceView` offers **Set up a new plug** (Bluetooth) and, for now, **From Smart Life**.
- Flow: find plug → enter Wi-Fi password (iOS won't reveal it) → plug joins → Ohm secures it → name it → optional **Replaces existing plug**, which carries over history and the PC helper link.
- Plug address, password and certificate go in the synced Keychain (same pattern as `PCHelperStore`), so the Mac offers the plug too.
- `project.yml`: `NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription`, Mac Bluetooth entitlement, and App Transport Security exceptions for private addresses only.

### 5. Home box: history and remote access
- New `HomeBox/`: RouterOS scripts for recording, WireGuard, time server and firewall. Placeholders only, no real keys.
  - The recorder writes `time,on,watts,total Wh` each minute and one summary line each hour.
  - It loops over a device list, with one folder per device, so another metering plug is one more list entry.
- **Firewall:** VPN clients reach only the plug, the MikroTik's history and the PC helper. Nothing but the WireGuard port is open to the internet.
- New `OhmKit/Sources/OhmKit/HomeBox/`: downloads new file parts over RouterOS's HTTPS REST API with a dedicated user that can't change settings, and feeds the existing `UsageHistory.merge`.
- `UsageHistory`: turn the running total into per-period energy, handle counter resets, and show recording gaps as gaps instead of holding the last value. Add hourly summaries that are never pruned (today `UsageModel` drops power after 14 days and energy after 400).
- `UsageView`: add **Year** (12 monthly bars; tap one to open that month), and back/forward arrows on every range to reach earlier days, weeks, months and years. A past day shows its power curve.
- Month and year tiles (average, peak, time on) use the hourly summaries. Today's Month view calculates them from at most 14 days of power data, so they are incomplete.
- Tests: month and year totals across daylight-saving changes, counter resets and gaps, and conversion of the old Tuya history.
- **Windows helper:** add HTTPS on the home network with its own certificate. Its fingerprint goes into the pairing QR code, and `PCHelperConfig` gets a matching optional field. The bearer token stays, and Windows Firewall allows only the home network. Tailscale mode keeps working until phase 6.
- Setup guides: `04-mikrotik-home-box.md`, `05-shelly-plug.md`, and an updated `03`.

### 6. Switch over, then remove Tuya
1. Run the new plug with a lamp for a week, then move the PC to it with the helper in dry-run mode, then for real.
2. After two weeks without problems, delete `OhmKit/Sources/OhmKit/Tuya/` (move `HTTPTransport.swift` out first), `TuyaAccountViews.swift`, the call budget, Tuya keys and setup guides 01-02. Remove Tailscale. Update `CLAUDE.md`, `README.md` and `design.md`.

## Adding more devices later

| Device | Works with this design? | Extra work |
|---|---|---|
| More Shelly plugs of this generation | Yes | None in the app: pair it, then add it to the recorder list |
| Other Shelly devices (relays, lights, sensors) | Yes, same pairing and API | New capability (e.g. brightness, temperature) and its controls |
| Other brands with an open local API (Tasmota, ESPHome) | Yes | A new `DeviceService`, plus that brand's pairing |
| Matter devices | Possible, a project of its own | Apple's own pairing flow; schedules with phones off need an Apple home hub or a stronger home box |
| Tuya / Smart Life devices | Not without Tuya | Pairing needs Tuya's cloud, so avoid buying these |

**Limit:** the MikroTik should cope with a few metering plugs (to be measured in phase 0). For many devices, or Matter, plan on moving to a mini PC. The app side stays the same.

None of these extra device types are built in this plan; phase 2 makes room for them.

## Verification

| Where | What |
|---|---|
| Windows | Phase 0 checks; `dotnet test` for the helper |
| GitHub's Macs, after a push | `swift test`, iOS and macOS builds |
| Real iPhone and Mac only | Bluetooth pairing, local-network prompt, certificate pinning on private addresses, WireGuard on mobile data, charts |

**Final test with the real PC:** on mobile data, read the watts, open the month and year charts, shut the PC down (Windows closes, watts drop, then the plug switches off), and switch it back on. Repeat with the helper stopped, and with the VPN dropped halfway: the plug must stay on. Then block Tuya's servers and confirm everything still works.

## Known weak points
- The MikroTik is the least certain part: 64 MB RAM, 16 MB storage, and no reports found of this exact use. Phase 0 decides.
- If the USB stick dies, minute readings older than 14 days are lost. Hourly history that Ohm already downloaded survives on the iPhone and Mac. Copy the stick to a PC now and then.
- Shelly is still a vendor: a takeover bid was reported in September 2026, and firmware 2.x broke some integrations. Update firmware deliberately.
- If the internet provider moves the home connection to a shared address, remote access stops; home use is unaffected.

## Technical notes for the build

**Shelly pairing over Bluetooth** (published by Shelly, who say to check against their API docs):

| Characteristic | UUID |
|---|---|
| Service | `5f6d4f53-5f52-5043-5f53-56435f49445f` |
| Data | `5f6d4f53-5f52-5043-5f64-6174615f5f5f` |
| TX control | `5f6d4f53-5f52-5043-5f74-785f63746c5f` |
| RX control | `5f6d4f53-5f52-5043-5f72-785f63746c5f` |

- **To send:** write the length to TX control as 4 big-endian bytes, then the JSON to Data. **To receive:** read the length from RX control, then read Data in chunks.
- `WiFi.SetConfig` sets the Wi-Fi. Do the rest over the home network once the plug has an address.

**Shelly API**
- **Login:** user `admin`, SHA-256 digest. `Shelly.SetAuth` takes `ha1 = SHA256(admin:<device id>:<password>)`. From firmware 2.0 a nonce lasts 1 hour; a `401` with `stale=true` means get a new one.
- **URLSession:** no Apple statement was found that it supports SHA-256 digest, so build the header in `ShellyClient`.
- **Readings:** `Switch.GetStatus` gives `output`, `apower` (W) and `aenergy.total` (Wh). The counter survives power loss, but handle drops anyway.
- **Countdown:** `Switch.Set` with `on` = the current state and `toggle_after` = seconds. How to cancel one without switching isn't documented clearly; test it with a lamp.
- **Schedules:** cron with seconds and an optional year. Check that the plug's firmware accepts the year field.
- **After a power cut** the plug has no time until it syncs, and schedules wait for that.

**RouterOS**
- **Space:** install only the packages needed. Storage is 16 MB, and the main package alone takes about 11 MB.
- **Recorder:** `/system/scheduler` with `/tool/fetch` (`http-auth-scheme=digest`) and `:deserialize` (RouterOS 7.13+).
- **File size:** scripts can only handle file contents up to about 60 KB, so keep the per-day and per-month files below that.
- **Reading files:** `/file/read` returns at most 32,768 bytes per request. Its user needs the policies `read`, `ftp`, `test`, `api` and `rest-api`. Don't grant `write`, `policy` or `sensitive`, and limit the addresses it can log in from.
- **Network:** the MikroTik is an ordinary client of the main router, so VPN traffic needs masquerading for the plug and PC to answer. WireGuard's allowed addresses should list only those devices, not the whole home network.
- **Encryption:** the REST API uses Basic login, so use HTTPS only (`www-ssl`).

**Apple**
- Local-network permission applies on iOS and on macOS 15 and later. VPN traffic isn't covered by it.
- Apple's documents disagree on whether `NSAllowsLocalNetworking` covers raw IP addresses. Add address-range exceptions and test on real devices.

## Still unknown

- Whether RouterOS can log in to a plug on firmware 2.x.
- How this MikroTik copes with months of recording.
- Whether the plug's relay holds during a firmware update.
- How often the plug refreshes its watt reading.
- Which firmware new plugs ship with, and so whether they use HTTP or HTTPS.

## Sources

Read on 2026-12-20.

- **Shelly:** [Plug M Gen3](https://shelly-api-docs.shelly.cloud/gen2/Devices/Gen3/ShellyPlugMG3), [Bluetooth](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/BLE), [Bluetooth protocol](https://us.shelly.com/blogs/documentation/kbsa-communicating-with-shelly-devices-via-bluetoo), [setup window and time](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Sys), [Switch](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Switch), [Schedule](https://shelly-api-docs.shelly.cloud/gen2/ComponentsAndServices/Schedule), [login](https://shelly-api-docs.shelly.cloud/gen2/General/Authentication), [HTTPS](https://shelly-api-docs.shelly.cloud/gen2/General/CustomHTTPSCertificates), [changelog](https://shelly-api-docs.shelly.cloud/gen2/changelog), [takeover bid](https://therecursive.com/schneider-electric-makes-eur1-2-billion-offer-for-bulgarias-shelly-group)
- **MikroTik:** [hAP ac lite](https://mikrotik.com/product/RB952Ui-5ac2nD), [packages](https://manual.mikrotik.com/docs/getting-started/installation-and-upgrade/packages/), [fetch](https://manual.mikrotik.com/docs/system-information-and-utilities/fetch/), [files](https://manual.mikrotik.com/docs/system-information-and-utilities/files/), [REST API](https://manual.mikrotik.com/docs/developer-guides/rest-api/), [scheduler](https://manual.mikrotik.com/docs/system-information-and-utilities/scheduler/), [NTP](https://manual.mikrotik.com/docs/system-information-and-utilities/ntp/), [WireGuard](https://manual.mikrotik.com/docs/virtual-private-networks/wireguard/), [digest login to a Shelly, user report](https://forum.mikrotik.com/t/fetch-returns-failure-unexpected-payload-received/178197)
- **Tuya plug:** [TinyTuya](https://github.com/jasonacox/tinytuya), [tuya-local](https://github.com/make-all/tuya-local), [tuya-cloudcutter](https://github.com/tuya-cloudcutter/tuya-cloudcutter), [patched firmware](https://github.com/tuya-cloudcutter/tuya-cloudcutter/wiki/Known-Patched-Firmware)
- **Apple and VPN:** [local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), [NSAllowsLocalNetworking](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking), [MatterSupport](https://developer.apple.com/documentation/mattersupport), [one VPN at a time](https://tailscale.com/docs/reference/faq/other-vpns)
- **Build checks:** [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [xcode-27 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
