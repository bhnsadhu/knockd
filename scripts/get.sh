#!/bin/bash
# One-line install of the latest release:
#   curl -fsSL https://raw.githubusercontent.com/bhnsadhu/knockd/main/scripts/get.sh | bash
set -euo pipefail

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading Knockd…"
curl -fsSL https://github.com/bhnsadhu/knockd/releases/latest/download/Knockd.zip -o "$tmp/Knockd.zip"
ditto -x -k "$tmp/Knockd.zip" "$tmp"
bash "$tmp/Knockd/install.sh"
