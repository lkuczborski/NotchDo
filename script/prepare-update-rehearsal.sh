#!/usr/bin/env bash
set -euo pipefail
umask 077
# Builds only. Root QA operator acquires shared UI lock before server/app launch.
# No production app, feed, reminders or preferences are used. An explicitly
# selected existing identity may sign fixture code; no Keychain items are changed.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/script/sparkle-bundle.sh"
[[ $# -ge 2 ]] || { echo "usage: $0 <new-output-directory> <resolved-swiftpm-scratch> [loopback-port] [--signing-identity <Developer ID identity>]" >&2; exit 2; }
OUTPUT="$1"
SCRATCH="$2"
shift 2
PORT=8941
IDENTITY=-
if [[ $# -gt 0 && "$1" != --* ]]; then PORT="$1"; shift; fi
if [[ $# -gt 0 ]]; then
    [[ $# == 2 && "$1" == --signing-identity && "$2" == 'Developer ID Application:'* ]] || { echo 'Only an explicit Developer ID Application identity is supported.' >&2; exit 2; }
    IDENTITY="$2"
fi
[[ "$PORT" =~ ^[0-9]+$ && "$PORT" -ge 1024 && "$PORT" -le 65535 ]] || exit 2
[[ ! -e "$OUTPUT" ]] || { echo 'Choose a new output directory; existing fixture apps are never overwritten.' >&2; exit 1; }
mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd -P)"
case "$OUTPUT/" in /private/tmp/*) ;; *) echo 'Fixture output must be under /private/tmp.' >&2; exit 1 ;; esac
FRAMEWORK="$SCRATCH/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
[[ -d "$FRAMEWORK/Sparkle.framework" ]] || exit 1
mkdir -p "$OUTPUT/feed" "$OUTPUT/binaries"
trap 'rm -f "$OUTPUT/feed/ephemeral-private-key"' EXIT
xcrun swiftc -parse-as-library -module-cache-path "$OUTPUT/cache" "$ROOT/script/fixtures/RehearsalSigningTool.swift" -o "$OUTPUT/sign-fixture"
"$OUTPUT/sign-fixture" key "$OUTPUT/feed"
PUBLIC_KEY="$(cat "$OUTPUT/feed/public-key.txt")"
for ARCH in arm64 x86_64; do
    xcrun swiftc -parse-as-library -swift-version 5 -target "$ARCH-apple-macosx14.0" -module-cache-path "$OUTPUT/cache" \
        -F "$FRAMEWORK" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
        "$ROOT/script/fixtures/RehearsalApp.swift" "$ROOT/script/fixtures/RehearsalAppDelegate.swift" "$ROOT/script/fixtures/RehearsalModel.swift" \
        -o "$OUTPUT/binaries/$ARCH"
done
lipo -create "$OUTPUT/binaries/arm64" "$OUTPUT/binaries/x86_64" -output "$OUTPUT/binaries/NotchDoUpdateRehearsal"
cat > "$OUTPUT/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.temporary-exception.mach-lookup.global-name</key><array><string>com.luku.NotchDo.UpdateRehearsal-spks</string><string>com.luku.NotchDo.UpdateRehearsal-spki</string></array>
</dict></plist>
PLIST
for VERSION in 1 2; do
    APP="$OUTPUT/v$VERSION/NotchDo Update Rehearsal.app"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$OUTPUT/binaries/NotchDoUpdateRehearsal" "$APP/Contents/MacOS/NotchDoUpdateRehearsal"
    cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/"
    cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NotchDoUpdateRehearsal</string>
<key>CFBundleIdentifier</key><string>com.luku.NotchDo.UpdateRehearsal</string>
<key>CFBundleName</key><string>NotchDo Update Rehearsal</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleShortVersionString</key><string>0.0.$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>SUFeedURL</key><string>http://127.0.0.1:$PORT/appcast.xml</string>
<key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>
<key>SUEnableInstallerLauncherService</key><true/>
<key>SUEnableDownloaderService</key><true/>
<key>SUEnableSystemProfiling</key><false/>
<key>SUEnableAutomaticChecks</key><false/>
<key>SUAutomaticallyUpdate</key><false/>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
    sparkle_embed_framework "$APP" "$SCRATCH"
    sparkle_validate_bundle "$APP" universal
    sparkle_sign_framework "$APP" "$IDENTITY"
    SIGN_FLAGS=(--force --sign "$IDENTITY" --identifier com.luku.NotchDo.UpdateRehearsal)
    if [[ "$IDENTITY" == - ]]; then
        SIGN_FLAGS+=(--requirements '=designated => identifier "com.luku.NotchDo.UpdateRehearsal"')
    else
        SIGN_FLAGS+=(--options runtime --timestamp)
    fi
    codesign "${SIGN_FLAGS[@]}" --entitlements "$OUTPUT/entitlements.plist" "$APP"
    codesign --verify --deep --strict --all-architectures "$APP"
    if [[ "$IDENTITY" != - ]]; then
        TEAM="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
        [[ -n "$TEAM" && "$TEAM" != not\ set ]] || exit 1
        FRAMEWORK_BUNDLE="$APP/Contents/Frameworks/Sparkle.framework"
        for CODE in "$APP" "$FRAMEWORK_BUNDLE" "$FRAMEWORK_BUNDLE/Versions/B/Autoupdate" \
            "$FRAMEWORK_BUNDLE/Versions/B/Updater.app" "$FRAMEWORK_BUNDLE/Versions/B/XPCServices/Installer.xpc" \
            "$FRAMEWORK_BUNDLE/Versions/B/XPCServices/Downloader.xpc"; do
            DETAILS="$(codesign -dvvv "$CODE" 2>&1)"
            grep -Fx "TeamIdentifier=$TEAM" <<< "$DETAILS" >/dev/null
            grep -E 'flags=.*runtime' <<< "$DETAILS" >/dev/null
            grep -F 'Authority=Developer ID Application:' <<< "$DETAILS" >/dev/null
        done
        # Read-only assessment is evidence, not a notarization operation. A
        # rejection is expected without a ticket; retain the actual result.
        ASSESSMENT=0
        spctl --assess --type execute --verbose=4 "$APP" > "$OUTPUT/gatekeeper-v$VERSION.txt" 2>&1 || ASSESSMENT=$?
        printf 'Gatekeeper v%s status: %s (see gatekeeper-v%s.txt)\n' "$VERSION" "$ASSESSMENT" "$VERSION"
    fi
    codesign -d --entitlements :- "$APP" > "$OUTPUT/host-entitlements-v$VERSION.plist" 2>/dev/null
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$OUTPUT/host-entitlements-v$VERSION.plist")" == true ]]
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.mach-lookup.global-name:0' "$OUTPUT/host-entitlements-v$VERSION.plist")" == com.luku.NotchDo.UpdateRehearsal-spks ]]
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.mach-lookup.global-name:1' "$OUTPUT/host-entitlements-v$VERSION.plist")" == com.luku.NotchDo.UpdateRehearsal-spki ]]
done
ditto -c -k --sequesterRsrc --keepParent "$OUTPUT/v2/NotchDo Update Rehearsal.app" "$OUTPUT/feed/NotchDo-Update-Rehearsal-v2.zip"
"$OUTPUT/sign-fixture" feed "$OUTPUT/feed" "$PORT"
mkdir -p "$OUTPUT/installed"
ditto "$OUTPUT/v1/NotchDo Update Rehearsal.app" "$OUTPUT/installed/NotchDo Update Rehearsal.app"
cat <<RESULT
Prepared isolated fixtures (signing identity: $IDENTITY).
Not notarized and never distributable. No artifacts uploaded.
No app launched and no preferences changed. Temporary private key deleted.
After acquiring the shared QA lock, root may run:
  python3 -m http.server $PORT --bind 127.0.0.1 --directory '$OUTPUT/feed'
  open -n '$OUTPUT/installed/NotchDo Update Rehearsal.app'
Copy available.xml, no-update.xml, invalid-signature.xml, corrupt-archive.xml,
missing-archive.xml or malformed.xml to feed/appcast.xml between checks.
Stop the server for offline.
Use version 1 from v1/ to reset the installed fixture ONLY after quitting it.
Do not claim notarization or Gatekeeper acceptance from this rehearsal.
RESULT
