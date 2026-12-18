#!/bin/bash
# Use two distinct bundle identities and the same discovery path as the Mac app.
# Usage: scripts/verify-live.sh [debug|release] [path/to/CenterField.app]
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
[[ "$mode" == debug || "$mode" == release ]] || exit 2
swift build -c "$mode" --product CenterFieldProbe
bin="$(swift build -c "$mode" --show-bin-path)"
if [[ -n "${2:-}" ]]; then
    codesign --verify --deep --strict "$2"
    relay="$2/Contents/Helpers/CenterFieldRelay"
else
    swift build -c "$mode" --product CenterFieldRelay
    relay="$bin/CenterFieldRelay"
fi
[[ -x "$relay" ]]
export CF_PROBE_WRITERS
CF_PROBE_WRITERS="$(mktemp -d)"
trap 'rm -rf "$CF_PROBE_WRITERS"' EXIT
for hz in 750 1500; do
    name="Signal$hz"
    app="$CF_PROBE_WRITERS/$name.app"
    mkdir -p "$app/Contents/MacOS"
    ditto --noextattr --norsrc "$bin/CenterFieldProbe" "$app/Contents/MacOS/$name"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.centerfield.probe.$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - --timestamp=none "$app"
    codesign --verify --strict "$app"
done
"$bin/CenterFieldProbe" recovery "$relay"
"$bin/CenterFieldProbe" two-inputs "$relay"
