# Ohm: development

## Layout

```
Ohm/
├── OhmKit/                     Swift package: all logic, no UI (iOS 27 / macOS 27)
│   ├── Sources/OhmKit/Tuya/    TuyaSigner, TuyaClient, API models
│   ├── Sources/OhmKit/Devices/ SmartDevice, PlugReading, ComputerPowerState
│   └── Tests/OhmKitTests/      offline tests + read-only live tests
├── docs/                       design, setup guides, this file
├── Secrets.local.example.json  template (committed, always blank)
└── Secrets.local.json          your real keys (git-ignored, never commit)
```

## Secrets

1. Copy `Secrets.local.example.json` to `Secrets.local.json`.
2. Fill in `accessId`, `accessSecret`, `baseURL` and `deviceId`.
3. Only ever edit `Secrets.local.json`. The example file is committed, so it must stay blank.

The app itself will store keys in the Keychain (set in Settings). This file exists only for the live tests.

## Tests

```bash
cd OhmKit && swift test
```

The offline tests check signing against Tuya's official examples, plus the token handling and decoding.

```bash
cd OhmKit && OHM_LIVE=1 swift test --filter LiveTuyaTests
```

The live tests are read-only calls to the real plug. They **never** switch the plug, because that would cut power to the PC.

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
