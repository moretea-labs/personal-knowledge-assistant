#!/usr/bin/env bash
# Build and run Leafspan on a physically connected iPad.
# No hard-coded device identifiers or user-specific DerivedData locations.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/LeafspanIPad-DeviceRun"
BUNDLE_ID="com.moretea.pks.notes"
APP="$DERIVED_DATA/Build/Products/Debug-iphoneos/Leafspan.app"

BUILD_ONLY=false
DEVICE_ID=""
for argument in "$@"; do
  case "$argument" in
    --build-only) BUILD_ONLY=true ;;
    --help|-h)
      echo "Usage: $0 [--build-only] [physical-iPad-UDID]"
      echo "By default, selects the only available physical iPad."
      exit 0
      ;;
    *)
      if [[ -n "$DEVICE_ID" ]]; then
        echo "Only one device identifier may be specified." >&2
        exit 2
      fi
      DEVICE_ID="$argument"
      ;;
  esac
done

if [[ "$BUILD_ONLY" != true ]]; then
  # xcdevice provides device availability as structured JSON.
  DEVICE_ID="$(xcrun xcdevice list | python3 -c '
import json, sys
wanted = sys.argv[1]
devices = json.load(sys.stdin)
ipads = [
    d for d in devices
    if not d.get("simulator", True)
    and d.get("platform") == "com.apple.platform.iphoneos"
    and d.get("modelName", "").startswith("iPad")
    and d.get("available") is True
]
matches = [d for d in ipads if d.get("identifier") == wanted] if wanted else ipads
if len(matches) != 1:
    print("No unique, connected physical iPad is available.", file=sys.stderr)
    print("Unlock the iPad, connect it by USB, approve Trust, and keep Developer Mode enabled.", file=sys.stderr)
    print("Check Xcode > Window > Devices and Simulators, or pass its UDID explicitly.", file=sys.stderr)
    sys.exit(2)
print(matches[0]["identifier"])
' "$DEVICE_ID")"
fi

echo "Building signed Leafspan iPad device application..."
cd "$PROJECT_DIR"
xcodebuild -quiet \
  -project LeafspanIPad.xcodeproj \
  -scheme LeafspanIPad \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -allowProvisioningUpdates \
  build

codesign --verify --deep --strict "$APP"

if [[ "$BUILD_ONLY" == true ]]; then
  echo "Signed iOS device app ready: $APP"
  exit 0
fi

echo "Installing Leafspan on the connected physical iPad..."
xcrun devicectl device install app --device "$DEVICE_ID" "$APP"
echo "Launching Leafspan..."
xcrun devicectl device process launch --device "$DEVICE_ID" "$BUNDLE_ID"
echo "Leafspan physical iPad install and launch succeeded."
