#!/bin/bash
# Builds Knockd from source and installs it (asks for your password).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
bash dist/install.sh
