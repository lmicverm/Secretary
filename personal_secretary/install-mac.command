#!/bin/bash
# Builds Secretary and installs it in Applications. Double-click it in Finder, and again after an update.
set -euo pipefail
cd "$(dirname "$0")"

app="/Applications/Secretary.app"
build="$HOME/Library/Caches/SecretaryInstall"
log="$build/build.log"
mkdir -p "$build"

if [ -e "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "be.vermeir.secretary" ]; then
    echo "$app is a different app. Rename or move it, then try again."
    exit 1
fi

# xcode-select can point at the Command Line Tools, which cannot build apps.
if ! xcodebuild -version >/dev/null 2>&1; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    if ! xcodebuild -version; then
        echo "Xcode is not ready. Install it from the App Store, open it once, then try again."
        exit 1
    fi
fi

project=(-project Secretary.xcodeproj -scheme SecretaryMac -configuration Debug)

# The same team as in Xcode keeps access to the existing library and the saved mailbox key.
team=$(xcodebuild "${project[@]}" -showBuildSettings 2>/dev/null | awk '$1 == "DEVELOPMENT_TEAM" { print $3 }')
if [ -n "$team" ]; then
    signing=(-allowProvisioningUpdates)
else
    signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-)
fi

# Release needs iCloud entitlements from a paid Apple team, so this is an optimized Debug build.
echo "Building Secretary. This can take a few minutes..."
if ! xcodebuild build "${project[@]}" -destination "generic/platform=macOS" -derivedDataPath "$build" \
    SWIFT_OPTIMIZATION_LEVEL=-O ENABLE_DEBUG_DYLIB=NO "${signing[@]}" >"$log" 2>&1; then
    grep "error:" "$log" | sort -u || tail -20 "$log"
    echo "The build failed. The installed app was not changed. Full log: $log"
    exit 1
fi

built="$build/Build/Products/Debug/SecretaryMac.app"
codesign --verify --deep --strict "$built"

osascript -e 'tell application id "be.vermeir.secretary" to quit' >/dev/null 2>&1 || true
for _ in $(seq 20); do
    pgrep -x SecretaryMac >/dev/null || break
    sleep 0.5
done
if pgrep -x SecretaryMac >/dev/null; then
    echo "Secretary is still running. Quit it, then try again."
    exit 1
fi

rm -rf "$app.new"
ditto "$built" "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
# A second copy with the same identifier could be opened instead of the installed one.
rm -rf "$built"

open "$app"
echo "Done. Secretary is in your Applications folder. You can close this window."
