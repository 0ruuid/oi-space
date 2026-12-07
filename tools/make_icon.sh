#!/bin/zsh
# Package the approved rounded sticker artwork as a multi-resolution macOS icon.
set -euo pipefail
repo=${0:A:h:h}
source="$repo/Resources/Icon/AppIcon.png"
out=${1:?Usage: tools/make_icon.sh /path/to/AppIcon.icns}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"
# Leave a transparent margin around the tile at every Finder/Dock size.
sips -z 824 824 -p 1024 1024 "$source" --out "$work/master.png" >/dev/null
for size in 16 32 128 256 512; do
  prefix="$work/AppIcon.iconset/icon_${size}x${size}"
  sips -z "$size" "$size" "$work/master.png" --out "$prefix.png" >/dev/null
  retina=$((size * 2))
  sips -z "$retina" "$retina" "$work/master.png" --out "$prefix@2x.png" >/dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o "$out"
