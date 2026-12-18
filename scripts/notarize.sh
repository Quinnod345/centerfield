#!/bin/bash
set -euo pipefail
# Usage: scripts/notarize.sh <Developer ID signed .app> <new-path.app>
# Sends the app to Apple's notary service through the developer account signed
# in to Xcode, waits for the answer and writes the stapled app to the new path.
# No password or key is read: Xcode's own session does the upload. Xcode signs
# the app again on the way, with the same identity and entitlements.
SOURCE="${1:?Give a signed .app}"
DEST="${2:?Give an unused .app destination}"
[[ -d "$SOURCE" && "$SOURCE" == *.app ]] || { echo "No app at $SOURCE" >&2; exit 2; }
[[ "$DEST" == *.app && ! -e "$DEST" ]] || { echo "Choose an unused .app destination." >&2; exit 2; }
NAME="$(basename "$SOURCE" .app)"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$SOURCE/Contents/Info.plist"; }
TEAM="$(codesign -dvv "$SOURCE" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
[[ -n "$TEAM" && "$TEAM" != "not set" ]] || { echo "Sign the app with a Developer ID first." >&2; exit 2; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ARCHIVE="$WORK/$NAME.xcarchive"
mkdir -p "$ARCHIVE/Products/Applications"
ditto "$SOURCE" "$ARCHIVE/Products/Applications/$NAME.app"
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>ApplicationProperties</key><dict>
<key>ApplicationPath</key><string>Applications/$NAME.app</string>
<key>Architectures</key><array><string>$(lipo -archs "$SOURCE/Contents/MacOS/$(plist CFBundleExecutable)" | awk '{print $1}')</string></array>
<key>CFBundleIdentifier</key><string>$(plist CFBundleIdentifier)</string>
<key>CFBundleShortVersionString</key><string>$(plist CFBundleShortVersionString)</string>
<key>CFBundleVersion</key><string>$(plist CFBundleVersion)</string>
<key>SigningIdentity</key><string>Developer ID Application</string>
<key>Team</key><string>$TEAM</string>
</dict>
<key>ArchiveVersion</key><integer>2</integer>
<key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
<key>Name</key><string>$NAME</string>
<key>SchemeName</key><string>$NAME</string>
</dict></plist>
PLIST
cat > "$WORK/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>$TEAM</string>
<key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
plutil -lint "$ARCHIVE/Info.plist" "$WORK/options.plist" > /dev/null
echo "Uploading $NAME $(plist CFBundleShortVersionString) ($(plist CFBundleVersion)) to the notary service"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$WORK/options.plist" \
    -exportPath "$WORK/uploaded" -allowProvisioningUpdates > "$WORK/upload.log" 2>&1 \
    || { tail -20 "$WORK/upload.log" >&2; exit 1; }
# Apple usually answers within a few minutes. Ask every half minute for up to an hour.
for attempt in $(seq 1 120); do
    rm -rf "$WORK/notarized"
    if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$WORK/notarized" > "$WORK/fetch.log" 2>&1; then
        break
    fi
    [[ "$attempt" -lt 120 ]] || { tail -20 "$WORK/fetch.log" >&2; echo "No answer from the notary service." >&2; exit 1; }
    sleep 30
done
APP="$WORK/notarized/$NAME.app"
codesign --verify --deep --strict "$APP"
xcrun stapler validate "$APP" > /dev/null
spctl -a -vv "$APP" 2>&1 | grep -q "source=Notarized Developer ID" || { spctl -a -vv "$APP" >&2; exit 1; }
mkdir -p "$(dirname "$DEST")"
ditto "$APP" "$DEST"
codesign --verify --deep --strict "$DEST"
spctl -a -vv "$DEST" 2>&1 | head -2
echo "$DEST"
