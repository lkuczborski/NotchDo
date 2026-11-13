#!/usr/bin/env bash
set -euo pipefail

# Isolated feature-testing and recording build. Never use this artifact for distribution.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/script/sparkle-bundle.sh"
SCENARIO="${1:-features}"
case "$SCENARIO" in features|first-list|permission) ;; *) echo "usage: $0 [features|first-list|permission]" >&2; exit 2 ;; esac
# The production app must not own the global shortcut during demo testing.
require_production_stopped() {
  local status=0
  pgrep -x NotchDo >/dev/null || status=$?
  case "$status" in
    0) echo "Quit the production NotchDo app before launching the demo; it may own the Quick Capture shortcut." >&2; exit 1 ;;
    1) ;;
    *) echo "Cannot check whether production NotchDo is running. Demo launch cancelled." >&2; exit 1 ;;
  esac
}
require_production_stopped

OUTPUT="${NOTCHDO_DEMO_OUTPUT:-/tmp/notchdo-demo}"
APP="$OUTPUT/NotchDo Demo.app"
swift build --package-path "$ROOT" --scratch-path "$OUTPUT/build" --configuration release -Xswiftc -DNOTCHDO_DEMO --product NotchDo
BIN="$(swift build --package-path "$ROOT" --scratch-path "$OUTPUT/build" --configuration release -Xswiftc -DNOTCHDO_DEMO --show-bin-path)/NotchDo"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NotchDoDemo"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Support/NotchDo.icns" "$APP/Contents/Resources/NotchDo.icns"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.luku.NotchDo.Demo' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName NotchDo Demo' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable NotchDoDemo' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :NSRemindersFullAccessUsageDescription' "$APP/Contents/Info.plist"
# Defense in depth: demo uses a simulated adapter and carries no production feed,
# verification key, or enabled installer/downloader services.
for key in SUFeedURL SUPublicEDKey SUEnableInstallerLauncherService SUEnableDownloaderService; do
  /usr/libexec/PlistBuddy -c "Delete :$key" "$APP/Contents/Info.plist" 2>/dev/null || true
done
sparkle_embed_framework "$APP" "$OUTPUT/build"
sparkle_sign_framework "$APP" -
sparkle_validate_bundle "$APP"
# No Reminders entitlement or usage description. The live adapters are not compiled.
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
pkill -x NotchDoDemo >/dev/null 2>&1 || true
# Check again in case production started while the demo was building.
require_production_stopped
/usr/bin/open -n --env "NOTCHDO_DEMO_SCENARIO=$SCENARIO" \
  --env "NOTCHDO_DEMO_UPDATE_AVAILABLE=${NOTCHDO_DEMO_UPDATE_AVAILABLE:-0}" "$APP"
sleep 1
pgrep -x NotchDoDemo >/dev/null
echo "Isolated demo running: $APP ($SCENARIO)"
