#!/usr/bin/env bash
# Shared by every app bundler. Source this file; it never launches an app.
# Sparkle 2 sandbox/signing guidance: https://sparkle-project.org/documentation/sandboxing/

sparkle_fail() {
    echo "error: Sparkle: $*" >&2
    return 1
}

sparkle_app_binary() {
    local executable
    executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$1/Contents/Info.plist")" || return 1
    [[ "$executable" != */* && -n "$executable" ]] || { sparkle_fail 'invalid app executable name'; return 1; }
    printf '%s/Contents/MacOS/%s\n' "$1" "$executable"
}

sparkle_rpaths() {
    /usr/bin/otool -l "$1" | /usr/bin/awk '
        $1 == "cmd" && $2 == "LC_RPATH" { in_rpath = 1; next }
        in_rpath && $1 == "path" { sub(/^[[:space:]]*path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print; in_rpath = 0 }
    ' | /usr/bin/sort -u
}

sparkle_embed_framework() {
    local app="$1" scratch="$2" source binary rpath
    local candidates=()
    # The binary target is pinned in Package.swift/Package.resolved. Do not pick
    # an arbitrary framework from a build product or a developer's machine.
    for source in "$scratch"/artifacts/*/*/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework; do
        [[ -d "$source" ]] && candidates+=("$source")
    done
    [[ ${#candidates[@]} == 1 ]] || { sparkle_fail "expected one resolved framework under $scratch/artifacts"; return 1; }
    source="${candidates[0]}"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$source/Resources/Info.plist")" == 2.10.1 ]] \
        || { sparkle_fail 'resolved framework is not the pinned 2.10.1'; return 1; }
    mkdir -p "$app/Contents/Frameworks"
    rm -rf "$app/Contents/Frameworks/Sparkle.framework"
    # ditto preserves the versioned framework's symbolic links and executable modes.
    /usr/bin/ditto "$source" "$app/Contents/Frameworks/Sparkle.framework"
    binary="$(sparkle_app_binary "$app")" || return 1
    # SwiftPM emits a development rpath into its artifact cache. Remove it from
    # the copied executable before signing so an extracted app is self-contained.
    while IFS= read -r rpath; do
        case "$rpath" in
            /*) [[ "$rpath" == /usr/lib/swift ]] || /usr/bin/install_name_tool -delete_rpath "$rpath" "$binary" ;;
        esac
    done < <(sparkle_rpaths "$binary")
    if ! sparkle_rpaths "$binary" | /usr/bin/grep -Fx '@executable_path/../Frameworks' >/dev/null; then
        /usr/bin/install_name_tool -add_rpath '@executable_path/../Frameworks' "$binary"
    fi
}

sparkle_sign_framework() {
    local app="$1" identity="$2" framework
    framework="$app/Contents/Frameworks/Sparkle.framework"
    local flags=(--force --sign "$identity")
    if [[ "$identity" != - ]]; then
        flags+=(--options runtime --timestamp)
    fi
    # Ad-hoc local/demo signatures deliberately omit hardened runtime. A real
    # Developer ID build keeps library validation and signs every component with
    # the same identity. Never use --deep for signing.
    /usr/bin/codesign "${flags[@]}" "$framework/Versions/B/XPCServices/Installer.xpc" || return 1
    # The official >=2.6 binary has an unsandboxed Downloader by default. Preserve
    # its supplied entitlements (currently empty), rather than inventing a shared
    # sandbox container or granting outgoing network access to the host app.
    /usr/bin/codesign "${flags[@]}" --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc" || return 1
    /usr/bin/codesign "${flags[@]}" "$framework/Versions/B/Autoupdate" || return 1
    /usr/bin/codesign "${flags[@]}" "$framework/Versions/B/Updater.app" || return 1
    /usr/bin/codesign "${flags[@]}" "$framework" || return 1
}

sparkle_validate_bundle() {
    local app="$1" architecture="${2:-}" binary framework file rpath dependency architectures
    binary="$(sparkle_app_binary "$app")" || return 1
    framework="$app/Contents/Frameworks/Sparkle.framework"
    [[ -L "$framework/Sparkle" && -L "$framework/Versions/Current" ]] \
        || { sparkle_fail 'framework symlinks were not preserved'; return 1; }
    for file in "$binary" "$framework/Versions/B/Sparkle" \
        "$framework/Versions/B/Autoupdate" \
        "$framework/Versions/B/Updater.app/Contents/MacOS/Updater" \
        "$framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer" \
        "$framework/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader"; do
        [[ -x "$file" ]] || { sparkle_fail "missing executable: $file"; return 1; }
        if [[ "$architecture" == universal ]]; then
            architectures="$(/usr/bin/lipo -archs "$file")" || return 1
            [[ " $architectures " == *' arm64 '* && " $architectures " == *' x86_64 '* ]] \
                || { sparkle_fail "missing universal slice: $file ($architectures)"; return 1; }
        fi
        while IFS= read -r rpath; do
            case "$rpath" in
                /*) [[ "$rpath" == /usr/lib/swift ]] || { sparkle_fail "nonportable rpath: $rpath"; return 1; } ;;
            esac
        done < <(sparkle_rpaths "$file")
        while IFS= read -r dependency; do
            case "$dependency" in
                /System/Library/*|/usr/lib/*|@rpath/*|@loader_path/*|@executable_path/*) ;;
                *) sparkle_fail "nonportable dependency: $dependency"; return 1 ;;
            esac
        done < <(/usr/bin/otool -L "$file" | /usr/bin/awk '/^[[:space:]]/ { sub(/^[[:space:]]*/, ""); sub(/ \(compatibility version.*/, ""); print }' | /usr/bin/sort -u)
    done
    sparkle_rpaths "$binary" | /usr/bin/grep -Fx '@executable_path/../Frameworks' >/dev/null \
        || { sparkle_fail 'app is missing its relative Frameworks runpath'; return 1; }
    /usr/bin/otool -L "$binary" | /usr/bin/grep -F '@rpath/Sparkle.framework/Versions/B/Sparkle' >/dev/null \
        || { sparkle_fail 'app is not linked to the bundled Sparkle framework'; return 1; }
}

sparkle_validate_host_entitlements() {
    local entitlements="$1" key
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$entitlements" 2>/dev/null)" == true ]] \
        || { sparkle_fail 'host is missing its app sandbox entitlement'; return 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.personal-information.calendars' "$entitlements" 2>/dev/null)" == true ]] \
        || { sparkle_fail 'host is missing its Reminders entitlement'; return 1; }
    key='com.apple.security.temporary-exception.mach-lookup.global-name'
    [[ "$(/usr/libexec/PlistBuddy -c "Print :$key:0" "$entitlements" 2>/dev/null)" == com.luku.NotchDo-spks && \
       "$(/usr/libexec/PlistBuddy -c "Print :$key:1" "$entitlements" 2>/dev/null)" == com.luku.NotchDo-spki ]] \
        || { sparkle_fail 'host installer Mach exceptions are incorrect'; return 1; }
    if /usr/libexec/PlistBuddy -c "Print :$key:2" "$entitlements" >/dev/null 2>&1; then
        sparkle_fail 'host has unexpected additional Mach exceptions'; return 1
    fi
    for key in com.apple.security.network.client com.apple.security.get-task-allow com.apple.security.cs.disable-library-validation; do
        if /usr/libexec/PlistBuddy -c "Print :$key" "$entitlements" >/dev/null 2>&1; then
            sparkle_fail "host has forbidden distribution entitlement: $key"; return 1
        fi
    done
}

sparkle_validate_helper_entitlements() {
    # Sparkle 2.10.1's prebuilt Downloader is unsandboxed with an empty dictionary;
    # the other helpers/framework have no entitlements. Do not silently broaden
    # these when re-signing. Revisit this check when upgrading the pinned binary.
    local entitlements="$1" dictionary
    [[ -s "$entitlements" ]] || return 0
    dictionary="$(/usr/bin/plutil -convert json -o - "$entitlements")" || return 1
    [[ "$dictionary" == '{}' ]] || { sparkle_fail 'helper has unexpected entitlements'; return 1; }
}

sparkle_validate_distribution_signing() (
    # Subshell keeps this temporary-file cleanup separate from the release script's trap.
    set -euo pipefail
    local app="$1" framework code architecture metadata team host_team verification_dir entitlements
    framework="$app/Contents/Frameworks/Sparkle.framework"
    verification_dir="$(mktemp -d "${TMPDIR:-/tmp}/notchdo-signing-verify.XXXXXX")"
    trap 'rm -rf "$verification_dir"' EXIT
    entitlements="$verification_dir/entitlements.plist"
    /usr/bin/codesign --verify --deep --strict --all-architectures "$app" || return 1
    host_team="$(/usr/bin/codesign -dvv "$app" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/ { print $2 }')"
    [[ -n "$host_team" && "$host_team" != 'not set' ]] \
        || { sparkle_fail 'distribution app is missing its signing team'; return 1; }
    for code in "$app" "$framework" \
        "$framework/Versions/B/XPCServices/Installer.xpc" \
        "$framework/Versions/B/XPCServices/Downloader.xpc" \
        "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app"; do
        for architecture in arm64 x86_64; do
            metadata="$(/usr/bin/codesign -dvv --arch "$architecture" "$code" 2>&1)" || return 1
            team="$(printf '%s\n' "$metadata" | /usr/bin/awk -F= '/^TeamIdentifier=/ { print $2 }')"
            [[ "$team" == "$host_team" ]] \
                || { sparkle_fail "signing team mismatch: $code ($architecture)"; return 1; }
            printf '%s\n' "$metadata" | /usr/bin/grep -E 'flags=.*runtime' >/dev/null \
                || { sparkle_fail "hardened runtime missing: $code ($architecture)"; return 1; }
            printf '%s\n' "$metadata" | /usr/bin/grep -F 'Authority=Developer ID Application:' >/dev/null \
                || { sparkle_fail "Developer ID signature missing: $code ($architecture)"; return 1; }
            /usr/bin/codesign -d --entitlements - --xml --arch "$architecture" "$code" > "$entitlements" 2>/dev/null || return 1
            if [[ "$code" == "$app" ]]; then
                sparkle_validate_host_entitlements "$entitlements" || return 1
            else
                sparkle_validate_helper_entitlements "$entitlements" || return 1
            fi
        done
    done
)
