#!/bin/zsh
# Render a size comparison from the installed bundle's actual icon resource.
# Usage: tools/icon_review.sh [out.png] [app path]
set -euo pipefail
here=${0:A:h}
out=${1:-/tmp/OiSpace-icon.png}
app=${2:-$HOME/Applications/OiSpace.app}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
icon=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist")
iconset="$work/Review.iconset"
iconutil -c iconset "$app/Contents/Resources/$icon" -o "$iconset"
swift "$here/icon_sheet.swift" "$out" "$iconset"/{icon_256x256,icon_32x32@2x,icon_32x32,icon_16x16}.png
echo "wrote $out"
