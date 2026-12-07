#!/bin/zsh
# Package an existing build as a drag-to-Applications disk image.
set -euo pipefail
if (( $# != 2 )); then
  print -u2 'Usage: tools/package-dmg.sh /path/to/OiSpace.app /path/to/output.dmg'
  exit 2
fi
app=${1:A}
output=${2:A}
codesign --verify --strict "$app"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/image"
ditto "$app" "$work/image/OiSpace.app"
ln -s /Applications "$work/image/Applications"
mkdir -p "${output:h}"
hdiutil create -volname OiSpace -srcfolder "$work/image" -format UDZO -fs HFS+ "$output"
hdiutil verify "$output"
