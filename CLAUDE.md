# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Ohm is a personal smart-home app for iPhone and Mac (SwiftUI, iOS 27 / macOS 27). It starts with one Tuya "Wi-Fi Smart Plug" (paired in Smart Life) that powers a Windows PC, and is built to add more devices later. It talks to the **Tuya cloud OpenAPI directly**; there is no server of our own. Design and decisions: `docs/design.md`. Build order: the "Build order" section there.

So far only `OhmKit/` exists, a Swift package holding all non-UI logic. The Xcode app (to be generated with XcodeGen) comes next.

## Commands

All of these run from `OhmKit/`:

| Task | Command |
|---|---|
| Build | `swift build` |
| Offline tests | `swift test` |
| One suite or test | `swift test --filter TuyaClientTests` or `swift test --filter "TuyaClientTests/retriesOnceAfterTokenInvalidError"` |
| Live tests (read-only, real plug) | `OHM_LIVE=1 swift test --filter LiveTuyaTests` |

Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest.

## Architecture (OhmKit)

- **`TuyaSigner`** is pure signing logic:
  - `stringToSign = METHOD\nContentSHA256\nSignatureHeaders\nURL`, with query parameters sorted by key.
  - `sign = HMAC-SHA256(clientID + [accessToken] + t + nonce + stringToSign)`, as uppercase hex. Token endpoints omit the access token.
  - Its tests use Tuya's two documented examples. Expected signatures in `TuyaClientTests` were computed independently in Python. If you change the signing, re-derive the expected values outside Swift; don't copy them from the Swift output.
- **`TuyaClient`** (an actor) runs every call through `perform()`, which handles signing, the envelope (`success` / `result` / `code` / `msg`), and errors.
  - **Token lifecycle:** cached, and refreshed 60 s before expiry via `/v1.0/token/{refresh}`. If the refresh fails it falls back to `grant_type=1`. Concurrent callers share one in-flight token `Task`.
  - **Token errors:** codes 1010 and 1011 clear the token and retry the call exactly once.
  - **Injected dependencies:** `HTTPTransport` (URLSession or `MockTransport`), a clock and a nonce generator. This keeps tests deterministic.
  - JSON is decoded with `.convertFromSnakeCase`.
- **`Devices/`** maps Tuya data into app concepts:
  - `PlugReading` turns raw data points into real units, using scales from the device specification (`/specifications`). If the specification is missing it falls back to `defaultScales`.
  - `ComputerPowerState` infers whether the PC is unpowered, in standby or running from the plug state and wattage.
  - `SmartDevice` derives capabilities from the data-point codes. UI should key off capabilities, not device type.

## Facts about the real plug

- **Device and region:** device ID in `Secrets.local.json` (`deviceId`), category `tdq` (not `cz`), Central Europe data center (`https://openapi.tuyaeu.com`).
- **Data points:**

  | Data point | Unit | Scale |
  |---|---|---|
  | `cur_power` | W | 1 |
  | `cur_voltage` | V | 1 |
  | `cur_current` | mA | 0 |
  | `add_ele` | kW·h | 3 |

- **`relay_status` `"2"`** means it restores its last state after a power outage.
- **Load:** about 100–130 W while the PC runs.
- **Switching the plug off cuts power to a running PC.** Never send `switch_1 = false` (or any command) to the real device from tests or scripts unless the user explicitly asks. Live tests must stay read-only.

## Secrets

- `Secrets.local.json` at the repo root is git-ignored and holds the real Tuya Access ID and Secret. The live tests read it; it's also where the device ID lives.
- `Secrets.local.example.json` is committed and must stay blank. The user once pasted real keys into it by mistake. Check that it's blank before every commit.
- The app itself will store credentials in the Keychain, not in this file.

## Working conventions

- **Docs:** all docs go in `docs/` (design in `docs/design.md`, setup guides in `docs/setup/NN-*.md`, dev notes in `docs/development.md`). Update them when behaviour or setup changes.
- **Superpowers:** don't use the `superpowers:*` skills unless the user names one.
- **Committing:** commit on your own when it's clearly safe:
  - the change is complete;
  - `swift test` passes;
  - nothing secret is staged (check that `Secrets.local.json` isn't staged and the example file is blank);
  - it's a coherent unit of work on `main`.

  If any of that is uncertain (failing or unrun tests, half-finished work, anything touching secrets or the git config, history rewrites, large deletions), don't commit. Tell the user what's ready and leave it to them. Never push; there's no remote.
