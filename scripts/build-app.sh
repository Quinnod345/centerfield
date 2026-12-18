#!/bin/bash
set -euo pipefail
# Usage: scripts/build-app.sh [debug|release] [new-path.app]
# Set CF_REVIEW_ROOT only for an isolated UI test bundle.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIGURATION="${1:-debug}"
DEST="${2:-$ROOT/.build/CenterField.app}"
IDENTITY="$(printenv CODESIGN_IDENTITY || echo -)"
NAME=CenterField
ID=dev.centerfield.app
ARGS=(-c "$CONFIGURATION")
if [[ -n "$(printenv CF_REVIEW_ROOT || true)" ]]; then
    [[ "$CF_REVIEW_ROOT" = /* && -d "$CF_REVIEW_ROOT" ]] || exit 2
    NAME=CenterFieldReview
    ID=dev.centerfield.review
    ARGS+=(--scratch-path .build/review -Xswiftc -DSTUDIO_QA)
fi
[[ "$CONFIGURATION" == release || "$CONFIGURATION" == debug ]] || exit 2
[[ "$DEST" == *.app && ! -e "$DEST" ]] || { echo "Choose an unused .app destination." >&2; exit 2; }
swift build "${ARGS[@]}" --product CenterField
swift build "${ARGS[@]}" --product CenterFieldRelay
BIN="$(swift build "${ARGS[@]}" --show-bin-path)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$NAME.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS"/{Resources,MacOS,Helpers}
ditto --noextattr --norsrc "$BIN/CenterField" "$CONTENTS/MacOS/$NAME"
ditto --noextattr --norsrc "$BIN/CenterFieldRelay" "$CONTENTS/Helpers/CenterFieldRelay"
ditto --noextattr --norsrc Sources/CenterField/Guide.md "$CONTENTS/Resources/Guide.md"
ditto --noextattr --norsrc LICENSE "$CONTENTS/Resources/LICENSE.txt"
if [[ -f Resources/AppIcon.icns ]]; then
    ditto --noextattr --norsrc Resources/AppIcon.icns "$CONTENTS/Resources/AppIcon.icns"
fi
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3.2</string>
<key>CFBundleVersion</key><string>16</string>
<key>NSHumanReadableCopyright</key><string>© 2026 Quinn O’Donnell</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAudioCaptureUsageDescription</key>
<string>Route sound from the apps or system mix you connect to your outputs.</string>
<key>NSMicrophoneUsageDescription</key>
<string>Route a chosen microphone into a mix or measure speaker timing and level from your seat. Room measurements stay on this Mac.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>Find nearby AirPlay speakers when you choose Find speakers. You decide which output to connect.</string>
<key>NSBonjourServices</key>
<array><string>_raop._tcp</string><string>_airplay._tcp</string></array>
</dict></plist>
PLIST
if [[ "$NAME" == CenterFieldReview ]]; then
    plutil -insert CFReviewSession -string "$(uuidgen)" "$CONTENTS/Info.plist"
    plutil -insert CFReviewRoot -string "$CF_REVIEW_ROOT" "$CONTENTS/Info.plist"
    plutil -insert LSUIElement -bool YES "$CONTENTS/Info.plist"
fi
printf 'APPL????' > "$CONTENTS/PkgInfo"
plutil -lint "$CONTENTS/Info.plist"
# A Developer ID signature carries Apple's timestamp, which notarization needs.
SIGN=(--force --sign "$IDENTITY")
if [[ "$IDENTITY" != "-" ]]; then
    SIGN+=(--timestamp --options runtime)
else
    SIGN+=(--timestamp=none)
fi
codesign "${SIGN[@]}" -i "$ID.relay" "$CONTENTS/Helpers/CenterFieldRelay"
if [[ "$IDENTITY" != "-" ]]; then
    SIGN+=(--entitlements Resources/CenterField.entitlements)
fi
codesign "${SIGN[@]}" "$APP"
chmod -R a+rX "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
mkdir -p "$(dirname "$DEST")"
ditto --noextattr --norsrc "$APP" "$DEST"
codesign --verify --deep --strict "$DEST"
echo "$DEST"
