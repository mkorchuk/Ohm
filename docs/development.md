# Ohm: development

## Layout

```
Ohm/
├── project.yml                 XcodeGen spec → Ohm.xcodeproj (generated, git-ignored)
├── App/                        SwiftUI app for iPhone + Mac (one multiplatform target)
│   ├── Model/                  AppModel, PlugModel, CredentialStore (Keychain)
│   └── Views/                  Home, PlugDetail, AddDevice, Settings
├── OhmKit/                     Swift package: all logic, no UI (iOS 27 / macOS 27)
│   ├── Sources/OhmKit/Tuya/    TuyaSigner, TuyaClient, API models
│   ├── Sources/OhmKit/Devices/ SmartDevice, PlugReading, ComputerPowerState
│   ├── Sources/OhmKit/PCHelper/ PCHelperClient, PCHelperConfig, SafeShutdown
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
2. Fill in `accessId`, `accessSecret`, `baseURL` and `deviceId`. Optionally, fill in `pcHelperURL` and `pcHelperToken` so Debug builds link the plug to the PC helper without pairing.
3. Only ever edit `Secrets.local.json`. The example file is committed, so it must stay blank.

The app itself will store keys in the Keychain (set in Settings). This file exists only for the live tests.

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
- **Project and build files:** it generates `Ohm.xcodeproj` if it's missing, and keeps its build output in the git-ignored `.build/DerivedData`.

With a paid developer account the installed app keeps working for a year. To install away from home, use TestFlight instead: Product → Archive → Distribute App → TestFlight Internal Only. An archive is a Release build, so enter the Tuya keys in the app's Settings once.

**Debug builds** copy `Secrets.local.json` into the app as `DevSecrets.json` (a post-build script), so the app connects without you typing the keys in. In Settings this shows as "Connected (Secrets.local.json, Debug build)". Release builds never include the file. Keys saved in Settings go to the Keychain, and those win over the dev file.

Devices added on the home screen are saved in UserDefaults. The home screen polls every device every 30 s (for the total watts and the card switches), and pauses while a plug screen is open on top of it; the plug screen polls its device every 10 s. All polling stops when the app is in the background, slows to every 2 min on the Mac while Ohm isn't the frontmost app, and backs off after errors (see `LivePolling.swift` and `PollBackoff`). The Tuya trial caps API calls: a 3 s poll once used up the whole quota (error `28841004`). On top of that, a per-device call budget (`CallBudget`, shown in Settings) counts every Tuya call this device makes in the month. When usage runs ahead of an even pace, it lengthens all automatic polling, and once only a 3% reserve is left, it stops automatic polling until the reset day. A screen's first read, switching and pull to refresh still work. The plug itself pushes new power readings to Tuya's cloud less often than that, so the watts can sit unchanged for a while.

Turning the plug **off** while the PC draws load asks for confirmation first, because it cuts power to a running PC. With a PC helper linked, the choice also offers **Shut Down PC** (below).

**Safe PC shutdown** (setup: [setup/03-pc-helper-and-tailscale.md](setup/03-pc-helper-and-tailscale.md)):
- **The flow:** `SafeShutdown.run` in OhmKit drives it through injected closures (read the plug, helper status, request shutdown, cut, sleep, clock). That keeps it fully testable: `SafeShutdownTests` checks that no failure, timeout or cancellation ever calls `cutPower`.
- **Where it runs:** `AppModel.turnPCOff` runs the flow in a task the model owns, so leaving the plug screen doesn't stop it. On iOS it asks for background time. If iOS ends the app anyway, the task is cancelled and the plug stays on. `AppModel.shutdowns[deviceID]` holds the latest step for the progress card (`ShutdownViews.swift`).
- **Helper links:** `[deviceID: PCHelperConfig]`, stored in the synced Keychain (`PCHelperStore`, account `pcHelpers`). Debug builds also read `pcHelperURL` and `pcHelperToken` from `Secrets.local.json`, for its `deviceId`.
- **Pairing link:** `ohm://pair-helper?url=<https url>&token=<token>`. The scheme is registered in `project.yml` (`info:` → `App/Info.plist`). `OhmApp.onOpenURL` sets `AppModel.pendingPairing`, and `HomeView` shows `PairHelperSheet`. The sheet is attached to the `NavigationStack` itself. Attached to the stack's root content, it froze navigation when a link arrived while a plug screen was open.
- **Helper API** (`WindowsHelper/src/OhmHelper.Core/HelperApi.cs`): `GET /v1/status` and `POST /v1/shutdown`, both with a `Bearer` token. The JSON field names in `Contracts.cs` are the contract with `PCHelperClient`.

**Schedules and timer:**
- The Schedules screen lists, adds, edits, enables and deletes Tuya cloud timers through `TuyaClient` (`timers`, `addTimer`, `updateTimer`, `setTimerEnabled`, `deleteTimers`).
- `PlugSchedule` converts a timer into app terms. Only timers with exactly one `switch_1` command count as schedules; the others are counted but never touched.
- The timer API needs an extra Tuya service ([setup step 2](setup/02-tuya-device-timer-service.md)). Without it, Tuya answers 28841101 and the screen explains what to do.
- As of 2026-12-11 only *listing* is verified against Tuya, and only up to the "not subscribed" error. Adding, editing, enabling and deleting follow Tuya's docs and the unit tests, but haven't run against the real API yet.
- The Timer sheet sends `countdown_1` in seconds; 0 cancels.
- Tuya doesn't report the remaining time reliably, so `PlugModel` keeps its own end date once it knows one.

**Usage history:**
- `UsageModel` (one per device, owned by `AppModel`) fetches `cur_power` and `add_ele` report logs and merges them into a `UsageHistory` cached at `Application Support/Usage/<device id>.json`.
- **Fetching:**
  - With an empty cache it fetches today's power reports and 30 days of energy reports; after that, only reports newer than the cache.
  - Each API call returns at most 100 reports, and a dense day of power is about 2,500.
  - It refreshes at most every 5 minutes, because the Tuya trial caps total API calls. Pull to refresh forces it.
- **Retention:** power samples are kept for 14 days, energy for 400.
- **The `add_ele` data point** is the energy used since the plug's *previous* report, not a running total. Sum it for totals; don't show it raw.

**Mac menu bar** (`App/Views/MenuBar.swift`, macOS only):
- `OhmApp` declares a single `Window` (id `main`) plus a `MenuBarExtra` with `.window` style on the Mac; iOS keeps a `WindowGroup`.
- `MenuBarLabel` polls `refreshReadings()` every 5 min; `MenuBarView` polls every 15 s while open and refreshes usage through `UsageModel.refreshIfNeeded()`.
- The Mac app has its own UserDefaults, so its device list is separate from the iPhone's: add the plug once on each.
- **Mac sheets** size to their content, and a `List` has none, so sheets use `.macSheetSize()` (in `Components.swift`).
- **Running a Mac build locally without a team:** build with `CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=` and open the `.app` from DerivedData.

**Theme:** colours come from `OhmPalette` (`App/Theme/Palette.swift`), read with `@Environment(\.palette)`, never hard-coded in views. `ThemeController` holds the System/Light/Dark choice (saved in UserDefaults as `appearance`). Change it only through `theme.switchTo(_:from:reduceMotion:)`, which runs the circular reveal in `App/Theme/ThemeTransition.swift`. That code snapshots the window, applies the change, then masks the snapshot with a growing hole. Sheets set their own `preferredColorScheme`, because an open sheet doesn't follow the root's change.

## Tests

```bash
cd OhmKit && swift test
```

The offline tests check signing against Tuya's official examples, plus the token handling and decoding.

```bash
cd OhmKit && OHM_LIVE=1 swift test --filter LiveTuyaTests
```

The live tests are read-only calls to the real plug. They **never** switch the plug, because that would cut power to the PC.

**Windows helper** (needs the .NET 10 SDK: `brew install dotnet@10`, then put `/opt/homebrew/opt/dotnet@10/bin` on your `PATH`):

```bash
cd WindowsHelper && dotnet test        # token, API and config tests (cross-platform)
WindowsHelper/scripts/publish.sh       # self-contained win-x64 Service + Tray → WindowsHelper/publish/OhmHelper/
```

Nothing in the tests or scripts calls a real helper's `/v1/shutdown`. On the PC, try the flow with `install.ps1 -DryRun` first.

## Facts about the PC plug (from the live API, 2026-12-11)

- **Category:** `tdq` (Tuya's "switch" category, not `cz`). Data center: Central Europe.
- **Data points and scales:**

  | Data point | Unit | Scale |
  |---|---|---|
  | `cur_power` | W | 1 |
  | `cur_voltage` | V | 1 |
  | `cur_current` | mA | 0 |
  | `add_ele` | kW·h | 3 |
  | `countdown_1` | s | 0 |

- **`relay_status` = `"2"`:** the plug restores its last state after a power outage.
- **Load:** about 106–132 W while the PC is running.
