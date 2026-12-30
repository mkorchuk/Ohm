# Ohm: development

## Layout

```
Ohm/
├── project.yml                 XcodeGen spec → Ohm.xcodeproj (generated, git-ignored)
├── App/                        SwiftUI app for iPhone + Mac (one multiplatform target)
│   ├── Model/                  AppModel, PlugModel, UsageModel, CredentialStore (Keychain)
│   ├── Setup/                  setting up a new plug over Bluetooth
│   └── Views/                  Home, PlugDetail, AddDevice, Settings
├── OhmKit/                     Swift package: all logic, no UI (iOS 27 / macOS 27)
│   ├── Sources/OhmKit/
│   │   ├── Networking/         HTTPTransport, PollBackoff, ServiceAddress, JSONValue
│   │   ├── HomeAssistant/      HomeAssistantClient, ShellyPlug, PlugScheduleStore, usage archive
│   │   ├── Devices/            SmartDevice, PlugReading, PlugSchedule, usage history and periods
│   │   ├── PlugSetup/          the steps and messages for setting up a new plug
│   │   └── PCHelper/           PCHelperClient, PCHelperConfig, SafeShutdown
│   └── Tests/OhmKitTests/      offline tests + read-only live tests
├── WindowsHelper/              .NET 10 Windows helper for the safe PC shutdown
│   ├── src/OhmHelper.Core/     API, token check, config (cross-platform, tested)
│   ├── src/OhmHelper.Service/  Windows Service (Kestrel on 127.0.0.1)
│   ├── src/OhmHelper.Tray/     tray icon + pairing QR code (WinForms)
│   ├── tests/                  xUnit tests (run on the Mac)
│   └── scripts/                publish.sh (Mac), install.ps1 / uninstall.ps1 (PC)
├── docs/                       design, setup guides, this file
├── Secrets.local.example.json  template (committed, always blank)
└── Secrets.local.json          your real keys (git-ignored, never commit)
```

## Secrets

1. Copy `Secrets.local.example.json` to `Secrets.local.json`.
2. Fill in `haURL` (Home Assistant's `https` address on Tailscale) and `haToken` (a long-lived access token of an administrator; [setup step 1](setup/01-mini-pc-home-assistant.md) shows how to make one). Optionally, fill in `deviceId`, `pcHelperURL` and `pcHelperToken` so Debug builds link that plug to the PC helper without pairing. `deviceId` is the plug's ID in Ohm: its hardware address, in lowercase without colons.
3. Only ever edit `Secrets.local.json`. The example file is committed, so it must stay blank.

The app itself keeps the address and token in the Keychain (entered in Ohm). This file is for the live tests and Debug builds.

## App

```bash
brew install xcodegen      # once
xcodegen generate          # after adding/removing files or editing project.yml
open Ohm.xcodeproj         # scheme "Ohm", run on an iPhone simulator or "My Mac"
```

### On your iPhone, without a cable

Pair the iPhone with Xcode once by cable (Window → Devices and Simulators). After that, Xcode reaches it over Wi-Fi whenever the iPhone is unlocked and on the same network as the Mac. You can then pick it as the run destination in Xcode, or run:

```bash
scripts/deploy-iphone.sh               # Debug build: build, install over Wi-Fi, launch
scripts/deploy-iphone.sh --release     # Release build (no Secrets.local.json inside)
scripts/deploy-iphone.sh --no-launch   # install without launching
```

How the script works:
- **iPhone:** it picks the paired iPhone, preferring one that's connected. If more than one is paired, set `OHM_DEVICE` to the iPhone's name or UDID.
- **Signing:** it signs with the paid team you're signed in to in Xcode. Set `OHM_TEAM` to choose another team. It passes the team to `xcodebuild` on the command line, because `project.yml` has no team and `xcodegen generate` drops whatever you picked in Xcode.
- **Project and build files:** it generates `Ohm.xcodeproj` if it's missing, and keeps its build output in `~/Library/Caches/Ohm-build`, because iCloud can damage it inside a synced project folder.

With a paid developer account the installed app keeps working for a year. To install away from home, use TestFlight instead: Product → Archive → Distribute App → TestFlight Internal Only. An archive is a Release build, so connect to Home Assistant in the app once.

**Debug builds** copy `Secrets.local.json` into the app as `DevSecrets.json` (a post-build script), so the app connects without you typing anything in. Release builds never include the file. A connection saved in the app goes to the Keychain, and that wins over the dev file.

**Talking to the plug:** every reading and command goes through Home Assistant's `shelly.command` action, which passes it on to the plug and returns the plug's own answer. So a reading is always fresh, and a plug that can't be reached gives an error instead of an old value.

**Devices** added on the home screen are saved in UserDefaults. A device's ID is the plug's hardware address, so its PC helper link survives removing and re-adding it. Home Assistant's own ID and sensor names can change, so `AppModel.syncWithHomeAssistant` refreshes them at launch.

**Errors on screen** are a `Problem` (OhmKit): a short title anyone understands, and the technical cause as its detail. Views show it with `ProblemNotice` or `ProblemCard`. Never show `localizedDescription` directly. `ProblemTests` keeps technical words out of the titles; add new error cases there.

**Changes from another device:** `AppModel.syncFromKeychain` picks up a connection or PC link that arrived through iCloud Keychain, whenever Ohm comes to the front and every 5 s on the "Connect Your Home" screen.

**Polling** (`LivePolling.swift`, `PollBackoff`): the plug screen reads its plug every 3 s, the home screen every 10 s (it pauses while a plug screen is open on top of it). Everything stops when the app is in the background, slows to 30 s on the Mac while Ohm isn't in front, and backs off after errors, up to 60 s.

**Moving from the Tuya version** (`LegacyCleanup.swift`): on first launch it deletes the old Tuya keys, devices and saved history. The old PC helper links are moved, not deleted: the "Your PC" screen of a new plug offers them, and nothing is linked until you tap.

Turning the plug **off** while the PC draws load asks for confirmation first, because it cuts power to a running PC. With a PC helper linked, the choice also offers **Shut Down PC** (below).

**Safe PC shutdown** (setup: [setup/02-pc-helper-and-tailscale.md](setup/02-pc-helper-and-tailscale.md)):
- **The flow:** `SafeShutdown.run` in OhmKit drives it through injected closures (read the plug, helper status, request shutdown, cut, sleep, clock). That keeps it fully testable: `SafeShutdownTests` checks that no failure, timeout or cancellation ever calls `cutPower`.
- **Where it runs:** `AppModel.turnPCOff` runs the flow in a task the model owns, so leaving the plug screen doesn't stop it. On iOS it asks for background time. If iOS ends the app anyway, the task is cancelled and the plug stays on. `AppModel.shutdowns[deviceID]` holds the latest step for the progress card (`ShutdownViews.swift`).
- **Helper links:** `[deviceID: PCHelperConfig]`, stored in the synced Keychain (`PCHelperStore`, account `pcHelpers`). Debug builds also read `pcHelperURL` and `pcHelperToken` from `Secrets.local.json`, for its `deviceId`.
- **Pairing link:** `ohm://pair-helper?url=<https url>&token=<token>`. The scheme is registered in `project.yml` (`info:` → `App/Info.plist`). `OhmApp.onOpenURL` sets `AppModel.pendingPairing`, and `HomeView` shows `PairHelperSheet`. The sheet is attached to the `NavigationStack` itself. Attached to the stack's root content, it froze navigation when a link arrived while a plug screen was open.
- **Helper API** (`WindowsHelper/src/OhmHelper.Core/HelperApi.cs`): `GET /v1/status` and `POST /v1/shutdown`, both with a `Bearer` token. The JSON field names in `Contracts.cs` are the contract with `PCHelperClient`.

**Schedules and timer:**
- Schedules live on the plug, which runs them itself, in its own time zone. If that differs from the phone's, the Schedules screen says so.
- `PlugSchedule` converts a plug's job into app terms and back. Only plain on/off jobs, weekly or once on a date, count as Ohm's. Anything else is counted as "other" and never changed or deleted.
- The plug has no "run once", so a one-off names its day, month and year. It stays on the plug after it ran and shows as done.
- `PlugScheduleStore` reads the plug's list before every change and refuses if the job isn't the one on screen, because the plug may reuse IDs. A plug holds at most 20 jobs.
- The timer uses the plug's `toggle_after`, which flips the switch when it ends. The plug sets the switch when a timer starts, so Ohm reads the state first and sends that same state back. If it isn't what the user saw, nothing is sent.

**Usage history:**
- `UsageArchive` (OhmKit, an actor) owns one file per plug, `Application Support/History/<device id>.json`, and tops it up from Home Assistant's `recorder.get_statistics`. `UsageModel` (one per device, owned by `AppModel`) publishes it to the screens and refreshes at most about once a minute.
- **Energy:** hourly rows are kept for good. 5-minute rows stand in only for hours that have no hourly row yet, such as the current one.
- **Power:** 5-minute samples are kept from yesterday on, then only the `DaySummary` of each day. A summary is replaced only by one that covers at least as much of the day.
- **Late rows:** each top-up asks again for the last 24 h of hourly rows. 5-minute power rows still missing after 48 h are assumed never to come.
- `UsagePeriod` is a calendar day, week, month or year in the home's time zone. Hour bars are counted in steps of 3600 s, so the hour repeated in autumn gets its own bar.
- `UsageArchive.firstDay` is where a first load starts: the day before the first plug joined.

**Setting up a new plug** (design: [design.md](design.md#setting-up-a-new-plug)):
- `PlugSetup` runs the steps against a `PlugLink`, so the tests use a fake one. `PlugRPC` packs calls into Shelly's Bluetooth format, over the app's `BluetoothPlugChannel` (CoreBluetooth). `HomeAssistantPairing` answers the forms of Home Assistant's Shelly integration.
- The advertisement layout and message format follow Home Assistant's `aioshelly` source, because Shelly's docs don't describe them.
- The simulator has no Bluetooth: use an iPhone or a Mac build signed with a team (Keychain needs it). It worked on the real plug (after a factory reset) on 2026-12-30, from an iPhone.
- Calls that carry a password drop the error text, because the plug or Home Assistant may quote it.

**Mac menu bar** (`App/Views/MenuBar.swift`, macOS only):
- `OhmApp` declares a single `Window` (id `main`) plus a `MenuBarExtra` with `.window` style on the Mac; iOS keeps a `WindowGroup`.
- `MenuBarLabel` polls `refreshReadings()` every 60 s; `MenuBarView` polls every 5 s while open and refreshes usage through `UsageModel.refreshIfNeeded()`.
- The Mac app has its own UserDefaults, so its device list is separate from the iPhone's: add the plug once on each.
- **Mac sheets** size to their content, and a `List` has none, so sheets use `.macSheetSize()` (in `Components.swift`).
- **Running a Mac build locally without a team:** build with `CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=` and open the `.app` from DerivedData.

**Theme:** colours come from `OhmPalette` (`App/Theme/Palette.swift`), read with `@Environment(\.palette)`, never hard-coded in views. `ThemeController` holds the System/Light/Dark choice (saved in UserDefaults as `appearance`). Change it only through `theme.switchTo(_:from:reduceMotion:)`, which runs the circular reveal in `App/Theme/ThemeTransition.swift`. That code snapshots the window, applies the change, then masks the snapshot with a growing hole. Sheets set their own `preferredColorScheme`, because an open sheet doesn't follow the root's change.

## Tests

```bash
cd OhmKit && swift test
```

The offline tests use a fake server and never touch the network.

```bash
cd OhmKit && OHM_LIVE=1 swift test --filter LiveHomeAssistantTests
```

The live tests only read from the real Home Assistant and plug. They **never** switch the plug or change its schedules. The plug also reports its location (`Sys.GetConfig`), so never print that answer.

**Windows helper** (needs the .NET 10 SDK: `brew install dotnet@10`, then put `/opt/homebrew/opt/dotnet@10/bin` on your `PATH`):

```bash
cd WindowsHelper && dotnet test        # token, API and config tests (cross-platform)
WindowsHelper/scripts/publish.sh       # self-contained win-x64 Service + Tray → WindowsHelper/publish/OhmHelper/
```

Nothing in the tests or scripts calls a real helper's `/v1/shutdown`. On the PC, try the flow with `install.ps1 -DryRun` first.

## Facts about the plug (read from the real one, 2026-12-30)

- **Model:** Shelly Plug M Gen3, firmware 2.2.2, in Home Assistant 2026.12.4.
- **Reading:** `Switch.GetStatus` returns on/off (`output`), `apower` (W), `voltage` (V), `current` (A) and, while a timer runs, its start and length.
- **Schedules:** `[second] minute hour day month weekday [year]`; the year works.
- **After a power cut** it restores its last state (`restore_last`). Its Shelly cloud connection is off.
- **Errors:** Home Assistant answers 400 for an unknown device and 500 when the plug rejects a command.
- **Statistics:** Home Assistant has 5-minute values for the last 10 days, and hourly ones for good.
- **Load:** the PC draws about 100–130 W while it runs (measured on the old plug).
