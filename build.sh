#!/bin/zsh
# Build and install a locally signed macOS application bundle.
set -euo pipefail
repo=${0:A:h}
app="$HOME/Applications/OiSpace.app"
scratch=${OISPACE_BUILD_DIR:-$HOME/Library/Developer/OiSpace/build}
config=release
launch=0
for arg in "$@"; do
  case "$arg" in
    --debug) config=debug ;;
    --open) launch=1 ;;
    *) print -u2 'Usage: ./build.sh [--debug] [--open]'; exit 2 ;;
  esac
done

swift build --package-path "$repo" --scratch-path "$scratch" -c "$config"
bin=$(swift build --package-path "$repo" --scratch-path "$scratch" -c "$config" --show-bin-path)/OiSpace

# Verify the candidate bundle before replacing the installed copy.
mkdir -p "${app:h}"
work=$(mktemp -d "${app:h}/.oispace-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/OiSpace.app"
resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources"
cp "$bin" "$bundle/Contents/MacOS/OiSpace"
cp -R "$repo/Resources/Licenses" "$repo/Resources/EmojiCatalog.txt" "$resources/"
cp "$repo/LICENSE" "$resources/LICENSE"
"$repo/tools/make_icon.sh" "$resources/AppIcon.icns"
sed "s/__BUILD__/$(date +%Y%m%d%H%M)/" "$repo/Resources/Info.plist.in" > "$bundle/Contents/Info.plist"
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
