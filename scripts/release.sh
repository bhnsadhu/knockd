#!/bin/bash
# Builds Knockd and publishes it as a GitHub release, which scripts/get.sh installs.
#   ./scripts/release.sh 1.0.0
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:?usage: ./scripts/release.sh VERSION}"
plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' support/Info.plist)"
if [[ "$plist_version" != "$version" ]]; then
    echo "support/Info.plist says $plist_version; set CFBundleShortVersionString to $version first." >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Commit your changes first, so the release matches the code." >&2
    exit 1
fi

./scripts/build.sh
rm -rf release
mkdir release
ditto dist release/Knockd
ditto -c -k --keepParent release/Knockd release/Knockd.zip
gh release create "v$version" release/Knockd.zip --title "Knockd $version" --generate-notes
echo "Released v$version."
