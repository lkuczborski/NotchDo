#!/usr/bin/env bash
set -euo pipefail

# Staging only. No GitHub upload, feed publication, or signing key mutation.
# Existing 0.3 users must install the first Sparkle release manually once.
usage() {
    cat <<'HELP'
usage: script/release.sh <version> [options]

Stage a universal, Developer ID signed, notarized app-only ZIP and an appcast
with independently verified Ed25519 archive signature. Nothing is published.
The release version/build must already be set in Support/Info.plist.

Required production inputs (flag or corresponding NOTCHDO_* environment):
  --signing-identity <name>   Developer ID identity (SIGNING_IDENTITY)
  --notary-profile <name>     Existing notarytool profile (NOTARY_PROFILE)
  --ed-key-account <name>     Existing Sparkle Keychain account (ED_KEY_ACCOUNT)
  --download-url <https-url>  Immutable URL of the exact ZIP filename (DOWNLOAD_URL)
  --release-notes <file>      UTF-8 plain-text release notes (RELEASE_NOTES)

Public configuration if not committed in Support/Info.plist:
  --feed-url <https-url>      Owned stable appcast endpoint (FEED_URL)
  --public-key <base64>       Existing public key (PUBLIC_ED_KEY); NEVER a private key

Other options:
  --previous-appcast <file>   Latest deployed feed, reviewed/downloaded beforehand;
                             preserve its items and reject non-increasing builds.
  --previous-build <integer> Last published build, minimum/default 4.
  --output <directory>       Output root (RELEASE_OUTPUT); defaults to a unique
                             temporary directory outside the checkout.
  --scratch-path <directory> SwiftPM scratch (RELEASE_SCRATCH); default <output>/build.
  --preflight                Validate public configuration/version; stop before
                             Keychain access, app builds, signing or network.
  --skip-tests               Skip release tests for an already tested commit.
  --allow-dirty              Permit an uncommitted release candidate.
  -h, --help                 Show this help.

Pass latest deployed appcast or published build on each subsequent release.
The proposed https://notchdo.app/appcast.xml is not assumed to be deployed.
This script never generates, exports, rotates or deletes signing keys.

Before publishing:
  1. Rehearse check/download/install/relaunch and install-on-quit using two
     independently signed/notarized isolated fixture versions. Verify preferences,
     unsaved edits and failure cases. Never point a test updater at production.
  2. Review publication.json, appcast.xml and embedded plain-text release notes;
     confirm feed ownership and hardware/OS compatibility.
  3. Separately authorize/upload immutable ZIP/checksum first. Download the hosted
     archive and compare SHA-256, then publish appcast.xml last to SUFeedURL.
  4. Verify served appcast bytes. Do not describe a local stage as published.

Upstream: https://sparkle-project.org/documentation/publishing/
          https://sparkle-project.org/documentation/sandboxing/
HELP
}
die() { echo "error: $*" >&2; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/script/sparkle-bundle.sh"
VERSION=""
SIGNING_IDENTITY="${NOTCHDO_SIGNING_IDENTITY:-}"
NOTARY_PROFILE="${NOTCHDO_NOTARY_PROFILE:-}"
ED_KEY_ACCOUNT="${NOTCHDO_ED_KEY_ACCOUNT:-}"
DOWNLOAD_URL="${NOTCHDO_DOWNLOAD_URL:-}"
NOTES="${NOTCHDO_RELEASE_NOTES:-}"
FEED_URL="${NOTCHDO_FEED_URL:-}"
PUBLIC_KEY="${NOTCHDO_PUBLIC_ED_KEY:-}"
OUTPUT="${NOTCHDO_RELEASE_OUTPUT:-}"
SCRATCH="${NOTCHDO_RELEASE_SCRATCH:-}"
PREVIOUS_BUILD=4
PREVIOUS_APPCAST=""
PREFLIGHT=0
SKIP_TESTS=0
ALLOW_DIRTY=0
TEMP_PATHS=()
cleanup() {
    local path
    for path in "${TEMP_PATHS[@]:-}"; do
        [[ -z "$path" ]] || rm -rf "$path"
    done
}
trap cleanup EXIT
while [[ $# -gt 0 ]]; do
    case "$1" in
        --signing-identity|--notary-profile|--ed-key-account|--download-url|--release-notes|--feed-url|--public-key|--output|--scratch-path|--previous-build|--previous-appcast)
            [[ $# -ge 2 && -n "$2" ]] || die "$1 requires a value"
            case "$1" in
                --signing-identity) SIGNING_IDENTITY="$2" ;;
                --notary-profile) NOTARY_PROFILE="$2" ;;
                --ed-key-account) ED_KEY_ACCOUNT="$2" ;;
                --download-url) DOWNLOAD_URL="$2" ;;
                --release-notes) NOTES="$2" ;;
                --feed-url) FEED_URL="$2" ;;
                --public-key) PUBLIC_KEY="$2" ;;
                --output) OUTPUT="$2" ;;
                --scratch-path) SCRATCH="$2" ;;
                --previous-build) PREVIOUS_BUILD="$2" ;;
                --previous-appcast) PREVIOUS_APPCAST="$2" ;;
            esac
            shift 2 ;;
        --preflight) PREFLIGHT=1; shift ;;
        --skip-tests) SKIP_TESTS=1; shift ;;
        --allow-dirty) ALLOW_DIRTY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) [[ -z "$VERSION" ]] || die "multiple versions provided"; VERSION="$1"; shift ;;
    esac
done
[[ "$VERSION" =~ ^v[0-9]+([.][0-9]+)*$ ]] || die "version must look like v0.4.0"
for command in codesign ditto git lipo plutil security shasum spctl swift xcrun; do
    command -v "$command" >/dev/null 2>&1 || die "missing required command: $command"
done
cd "$ROOT"
if (( ! ALLOW_DIRTY )); then
    [[ -z "$(git status --porcelain)" ]] || die "worktree is dirty; commit or use --allow-dirty"
fi
[[ -n "$OUTPUT" ]] || OUTPUT="$(mktemp -d /private/tmp/notchdo-release.XXXXXX)"
mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd -P)"
SCRATCH="${SCRATCH:-$OUTPUT/build}"
mkdir -p "$SCRATCH"
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
case "$OUTPUT/" in "$ROOT/"*) die "release output must be outside the source checkout" ;; esac
case "$SCRATCH/" in "$ROOT/"*) die "release scratch must be outside the source checkout" ;; esac
CONFIG_DIR="$(mktemp -d "$OUTPUT/config.XXXXXX")"
TEMP_PATHS+=("$CONFIG_DIR")
cp "$ROOT/Support/Info.plist" "$CONFIG_DIR/Info.plist"
TOOL="$SCRATCH/release-support"
xcrun swiftc -parse-as-library -module-cache-path "$SCRATCH/release-module-cache" \
    "$ROOT/script/ReleaseSupport.swift" -o "$TOOL"
CONFIG_ARGS=(--info "$CONFIG_DIR/Info.plist" --version "$VERSION" --previous-build "$PREVIOUS_BUILD")
[[ -z "$PREVIOUS_APPCAST" ]] || CONFIG_ARGS+=(--previous-appcast "$PREVIOUS_APPCAST")
[[ -z "$FEED_URL" ]] || CONFIG_ARGS+=(--feed-url "$FEED_URL")
[[ -z "$PUBLIC_KEY" ]] || CONFIG_ARGS+=(--public-key "$PUBLIC_KEY")
[[ -z "$DOWNLOAD_URL" ]] || CONFIG_ARGS+=(--download-url "$DOWNLOAD_URL")
[[ -z "$NOTES" ]] || CONFIG_ARGS+=(--notes "$NOTES")
"$TOOL" configure "${CONFIG_ARGS[@]}"
if (( PREFLIGHT )); then
    echo "Public configuration valid. Signing, hosting and rehearsal are not verified."
    exit 0
fi
[[ "$SIGNING_IDENTITY" == "Developer ID Application:"* ]] || die "provide a Developer ID Application identity"
[[ -n "$NOTARY_PROFILE" ]] || die "provide an existing notary profile"
[[ -n "$ED_KEY_ACCOUNT" ]] || die "provide an existing Sparkle Keychain account; no key is generated"
[[ -n "$DOWNLOAD_URL" ]] || die "provide the immutable archive download URL"
[[ -f "$NOTES" ]] || die "provide a plain-text release-notes file"
security find-identity -v -p codesigning | grep -F "\"$SIGNING_IDENTITY\"" >/dev/null \
    || die "selected Developer ID identity is unavailable"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null \
    || die "selected notary profile is unavailable"
if (( ! SKIP_TESTS )); then
    swift test --configuration release --scratch-path "$SCRATCH"
fi
swift build --configuration release --scratch-path "$SCRATCH" --arch arm64 --arch x86_64 --product NotchDo
BUILD_DIR="$(swift build --configuration release --scratch-path "$SCRATCH" --arch arm64 --arch x86_64 --show-bin-path)"
STAGE="$OUTPUT/$VERSION"
[[ ! -e "$STAGE" ]] || die "staging directory exists; choose fresh --output (immutable artifacts are never overwritten)"
APP="$STAGE/NotchDo.app"
ZIP_NAME="NotchDo-$VERSION-macos-universal.zip"
ZIP="$STAGE/$ZIP_NAME"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/NotchDo" "$APP/Contents/MacOS/NotchDo"
cp "$CONFIG_DIR/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Support/NotchDo.icns" "$APP/Contents/Resources/NotchDo.icns"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
chmod +x "$APP/Contents/MacOS/NotchDo"
plutil -lint "$APP/Contents/Info.plist" "$ROOT/Support/NotchDo.entitlements" >/dev/null
sparkle_embed_framework "$APP" "$SCRATCH"
sparkle_validate_bundle "$APP" universal
sparkle_sign_framework "$APP" "$SIGNING_IDENTITY"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp \
    --entitlements "$ROOT/Support/NotchDo.entitlements" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvvv "$APP" 2>&1 | grep -E 'flags=.*runtime' >/dev/null \
    || die "host app lacks hardened runtime"

# Preserve framework symlinks; notices travel inside Contents/Resources.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=4 "$APP"
rm "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
VERIFY_DIR="$(mktemp -d "$OUTPUT/verify.XXXXXX")"
TEMP_PATHS+=("$VERIFY_DIR")
ditto -x -k "$ZIP" "$VERIFY_DIR"
EXTRACTED="$VERIFY_DIR/NotchDo.app"
[[ -d "$EXTRACTED" ]] || die "archive does not have NotchDo.app at its root"
sparkle_validate_bundle "$EXTRACTED" universal
sparkle_validate_distribution_signing "$EXTRACTED"
xcrun stapler validate "$EXTRACTED"
spctl --assess --type execute --verbose=4 "$EXTRACTED"
[[ -f "$EXTRACTED/Contents/Resources/THIRD_PARTY_NOTICES.md" && -f "$EXTRACTED/Contents/Resources/LICENSE" ]] \
    || die "archive lacks licenses"
cmp "$APP/Contents/Info.plist" "$EXTRACTED/Contents/Info.plist"
SIGN_UPDATE="$SCRATCH/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$SIGN_UPDATE" ]] || die "Sparkle sign_update missing from resolved distribution"
# Sign the final stapled archive; independently verify its signature using the
# embedded public key to detect a wrong Keychain account without exposing secrets.
"$SIGN_UPDATE" --account "$ED_KEY_ACCOUNT" -p "$ZIP" > "$STAGE/archive.ed25519"
cp "$NOTES" "$STAGE/release-notes.txt"
STAGE_ARGS=(--info "$EXTRACTED/Contents/Info.plist" --version "$VERSION" --previous-build "$PREVIOUS_BUILD"
    --archive "$ZIP" --signature "$STAGE/archive.ed25519" --notes "$STAGE/release-notes.txt"
    --download-url "$DOWNLOAD_URL" --appcast "$STAGE/appcast.xml" --manifest "$STAGE/publication.json"
    --commit "$(git rev-parse HEAD)")
[[ -z "$PREVIOUS_APPCAST" ]] || STAGE_ARGS+=(--previous-appcast "$PREVIOUS_APPCAST")
"$TOOL" stage "${STAGE_ARGS[@]}"
(cd "$STAGE" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256")
cat <<RESULT
Validated publication files staged in:
  $STAGE

Nothing published. Review publication.json, complete the isolated two-version
rehearsal, then publish immutable archive assets first and appcast.xml last.
RESULT
