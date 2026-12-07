#!/bin/bash
# Removes Knockd: the motion-sensor service and the app. Keeps your triggers
# and teaching in ~/Library/Application Support/Knockd unless you pass --all.
# Also removes anything left from when the app was called KnockKnock.
set -euo pipefail

pkill -x Knockd 2>/dev/null || true
pkill -x KnockKnock 2>/dev/null || true
for label in com.knockd.sensor com.knockknock.knockd; do
    sudo launchctl bootout "system/$label" 2>/dev/null || true
    sudo rm -f "/Library/LaunchDaemons/$label.plist" "/Library/PrivilegedHelperTools/$label"
done
sudo rm -f /var/run/knockd.sock /var/run/knockknock.sock
rm -rf /Applications/Knockd.app /Applications/KnockKnock.app
if [[ "${1:-}" == "--all" ]]; then
    rm -rf "$HOME/Library/Application Support/Knockd" "$HOME/Library/Application Support/KnockKnock"
fi
echo "Knockd removed."
