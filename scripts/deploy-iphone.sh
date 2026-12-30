#!/usr/bin/env bash
# Build Ohm and install it on a paired iPhone over Wi-Fi (no cable), then launch it.
#
#   scripts/deploy-iphone.sh               # Debug build, first paired iPhone, then launch
#   scripts/deploy-iphone.sh --release     # Release build (no Secrets.local.json inside)
#   scripts/deploy-iphone.sh --no-launch   # install only
#
# Environment:
#   OHM_DEVICE  name or UDID of the iPhone, when more than one is paired
#   OHM_TEAM    Apple team ID for signing; default: the paid team signed in to Xcode
#
# The iPhone must have been paired with Xcode once (by cable), be on the same network
# as the Mac and be unlocked. See docs/development.md.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION=Debug
LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --release) CONFIGURATION=Release ;;
    --no-launch) LAUNCH=0 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

# Not in the project folder: iCloud syncs the Desktop and can damage the build database.
DERIVED_DATA="$HOME/Library/Caches/Ohm-build"
APP="$DERIVED_DATA/Build/Products/$CONFIGURATION-iphoneos/Ohm.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. The Xcode project is generated (and git-ignored); make it if it's missing.
if [ ! -d Ohm.xcodeproj ]; then
  echo "==> Generating Ohm.xcodeproj"
  xcodegen generate --quiet
fi

# 2. Pick the iPhone: OHM_DEVICE if set, else the paired iPhone (preferring one that's connected).
xcrun devicectl list devices --quiet --json-output "$TMP/devices.json" >/dev/null
DEVICE_LINE="$(OHM_DEVICE="${OHM_DEVICE:-}" python3 -I - "$TMP/devices.json" <<'PY'
import json, os, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
wanted = os.environ.get("OHM_DEVICE", "").strip().lower()
phones = []
for d in devices:
    hw, cp = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    name = d.get("deviceProperties", {}).get("name", "")
    udid = hw.get("udid", "")
    if hw.get("reality") != "physical" or hw.get("deviceType") != "iPhone" or not udid:
        continue
    if wanted and wanted not in (name.lower(), udid.lower(), d.get("identifier", "").lower()):
        continue
    if cp.get("pairingState") != "paired":
        continue
    phones.append((cp.get("tunnelState") == "connected", udid, name))
if not phones:
    sys.exit("No paired iPhone found" + (f" matching OHM_DEVICE={wanted!r}" if wanted else "")
             + ". Pair it once with a cable in Xcode (Window > Devices and Simulators).")
phones.sort(key=lambda p: not p[0])
if len(phones) > 1 and not wanted:
    print("More than one paired iPhone; using the first. Set OHM_DEVICE to choose.", file=sys.stderr)
print(f"{phones[0][1]}\t{phones[0][2]}")
PY
)"
UDID="${DEVICE_LINE%%$'\t'*}"
DEVICE_NAME="${DEVICE_LINE#*$'\t'}"

# 3. Signing team: OHM_TEAM if set, else the paid team Xcode is signed in to. Passed on the
#    command line so it survives `xcodegen generate` (project.yml has no team on purpose).
TEAM="${OHM_TEAM:-}"
if [ -z "$TEAM" ]; then
  defaults export com.apple.dt.Xcode "$TMP/xcode.plist" 2>/dev/null || true
  TEAM="$(python3 -I - "$TMP/xcode.plist" <<'PY' 2>/dev/null || true
import plistlib, sys
prefs = plistlib.load(open(sys.argv[1], "rb"))
teams = {t["teamID"] for acct in prefs.get("IDEProvisioningTeamByIdentifier", {}).values()
         for t in acct if not t.get("isFreeProvisioningTeam") and t.get("teamID")}
print(teams.pop() if len(teams) == 1 else "")
PY
)"
fi
TEAM_SETTING=()
[ -n "$TEAM" ] && TEAM_SETTING=("DEVELOPMENT_TEAM=$TEAM")

# 4. Build for the device.
echo "==> Building Ohm ($CONFIGURATION) for $DEVICE_NAME"
xcodebuild \
  -project Ohm.xcodeproj \
  -scheme Ohm \
  -configuration "$CONFIGURATION" \
  -destination "id=$UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  -allowProvisioningUpdates \
  -quiet \
  ${TEAM_SETTING[@]+"${TEAM_SETTING[@]}"} \
  build

# 5. Install over the network, then launch.
echo "==> Installing on $DEVICE_NAME"
xcrun devicectl device install app --quiet --device "$UDID" "$APP"

if [ "$LAUNCH" = 1 ]; then
  BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
  echo "==> Launching $BUNDLE_ID"
  xcrun devicectl device process launch --quiet --device "$UDID" --terminate-existing "$BUNDLE_ID" \
    || echo "Installed, but couldn't launch it. Is the iPhone unlocked?" >&2
fi

echo "==> Done"
