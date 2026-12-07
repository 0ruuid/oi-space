#!/bin/zsh
# Build a signed macOS application bundle.
set -euo pipefail
repo=${0:A:h}
app=${OISPACE_APP_PATH:-$HOME/Applications/OiSpace.app}
version=${OISPACE_VERSION:-0.1.0}
scratch=${OISPACE_BUILD_DIR:-$HOME/Library/Developer/OiSpace/build}
config=release
launch=0
universal=0
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  print -u2 "Invalid OISPACE_VERSION: $version"
  exit 2
fi
for arg in "$@"; do
  case "$arg" in
    --debug) config=debug ;;
    --open) launch=1 ;;
    --universal) universal=1 ;;
    *) print -u2 'Usage: ./build.sh [--debug] [--open] [--universal]'; exit 2 ;;
  esac
done

# Prepare and verify the bundle before replacing the destination.
mkdir -p "${app:h}"
work=$(mktemp -d "${app:h}/.oispace-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/OiSpace.app"
resources="$bundle/Contents/Resources"
binary="$bundle/Contents/MacOS/OiSpace"
mkdir -p "${binary:h}" "$resources"

build=(swift build --package-path "$repo" --scratch-path "$scratch" -c "$config")
if (( universal )); then
  slices=()
  for arch in arm64 x86_64; do
    target=(--triple "$arch-apple-macosx15.0")
    "${build[@]}" "${target[@]}"
    slices+=("$("${build[@]}" "${target[@]}" --show-bin-path)/OiSpace")
  done
  lipo -create "${slices[@]}" -output "$binary"
  lipo "$binary" -verify_arch arm64 x86_64
else
  "${build[@]}"
  cp "$("${build[@]}" --show-bin-path)/OiSpace" "$binary"
fi
cp -R "$repo/Resources/Licenses" "$repo/Resources/EmojiCatalog.txt" "$resources/"
cp "$repo/LICENSE" "$resources/LICENSE"
"$repo/tools/make_icon.sh" "$resources/AppIcon.icns"
sed -e "s/__VERSION__/$version/" -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" "$repo/Resources/Info.plist.in" > "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"

if (( launch )) && [[ -d "$app" ]]; then
  osascript -e "if application id \"com.iiabc.oispace\" is running then tell application id \"com.iiabc.oispace\" to quit"
fi
rm -rf "$app"
mv "$bundle" "$app"
print -r -- "Installed $app"
if (( launch )); then open "$app"; fi
