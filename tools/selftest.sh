#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
swift test --scratch-path "${OISPACE_BUILD_DIR:-$HOME/Library/Developer/OiSpace/build}"
