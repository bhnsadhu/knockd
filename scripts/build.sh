#!/bin/bash
# Builds dist/: Knockd.app, the knockd sensor service, its launchd plist, and
# the install/uninstall scripts. dist/ is what a release download contains.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

rm -rf dist
mkdir -p dist/Knockd.app/Contents/MacOS dist/Knockd.app/Contents/Resources
cp "$BIN/KnockdApp" dist/Knockd.app/Contents/MacOS/Knockd
cp support/Info.plist dist/Knockd.app/Contents/
cp support/AppIcon.icns dist/Knockd.app/Contents/Resources/
cp "$BIN/knockd" dist/knockd
cp support/com.knockd.sensor.plist dist/
cp scripts/install-from-folder.sh dist/install.sh
cp scripts/uninstall.sh dist/uninstall.sh

# Sign with an Apple Development certificate when there is one, so macOS
# keeps the Accessibility permission across rebuilds. Otherwise sign ad hoc,
# which works but asks for the permission again after every rebuild.
IDENTITY="${KNOCK_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
codesign --force --sign "$IDENTITY" dist/knockd
codesign --force --sign "$IDENTITY" dist/Knockd.app
[[ "$IDENTITY" == "-" ]] && echo "Signed ad hoc" || echo "Signed with $IDENTITY"

echo "Built dist/"
