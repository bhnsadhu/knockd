#!/bin/bash
# Installs Knockd from the folder this script is in: the motion-sensor
# service (macOS asks for your password) and the menu bar app.
# Shipped as install.sh in every build and release download.
set -euo pipefail
cd "$(dirname "$0")"

LABEL=com.knockd.sensor
HELPER=/Library/PrivilegedHelperTools/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist
LEGACY=com.knockknock.knockd  # the service from when the app was called KnockKnock

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Knockd needs a MacBook with Apple silicon: it listens to a motion sensor Intel Macs don't have." >&2
    exit 1
fi
if (( $(sw_vers -productVersion | cut -d. -f1) < 15 )); then
    echo "Knockd needs macOS 15 or later." >&2
    exit 1
fi
codesign --verify --strict knockd
codesign --verify --strict Knockd.app
plutil -lint "$LABEL.plist" >/dev/null
# Not every Apple silicon Mac has the sensor, so look before installing anything.
if ! ./knockd --check; then
    echo "Nothing was installed." >&2
    exit 1
fi

echo "Installing the motion-sensor service. macOS needs your password, because only root can read the sensor."
sudo -v
sudo install -d -m 755 -o root -g wheel /Library/PrivilegedHelperTools
sudo install -m 755 -o root -g wheel knockd "$HELPER.new"
sudo launchctl bootout "system/$LABEL" 2>/dev/null || true
sudo launchctl bootout "system/$LEGACY" 2>/dev/null || true
sudo rm -f "/Library/LaunchDaemons/$LEGACY.plist" "/Library/PrivilegedHelperTools/$LEGACY" /var/run/knockknock.sock
sudo mv -f "$HELPER.new" "$HELPER"
sudo install -m 644 -o root -g wheel "$LABEL.plist" "$PLIST"
sudo launchctl bootstrap system "$PLIST"

echo "Installing Knockd.app…"
pkill -x Knockd 2>/dev/null || true
pkill -x KnockKnock 2>/dev/null || true
# Wait for the old app to exit, or `open` below lands on the dying process.
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Knockd >/dev/null || pgrep -x KnockKnock >/dev/null || break; sleep 0.3; done
rm -rf /Applications/Knockd.app /Applications/KnockKnock.app
ditto Knockd.app /Applications/Knockd.app
open /Applications/Knockd.app

if grep -q '"sideModel"' "$HOME/Library/Application Support/Knockd/config.json" 2>/dev/null; then
    echo "Done. Your actions and your knock are kept."
else
    echo "Done. Click the hand icon in the menu bar and teach Knockd your knock."
fi
