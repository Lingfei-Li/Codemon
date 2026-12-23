#!/bin/bash
# Package an already-built Codemon.app without changing its signature.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:-$root/.build/Codemon.app}"
output="${2:-$root/.build/Codemon.dmg}"
if [[ ! -d "$app/Contents/MacOS" ]]; then
  echo "Usage: $0 [path/to/Codemon.app] [output.dmg]" >&2
  echo "Build Codemon.app first (see installer/README.md)." >&2
  exit 1
fi
app="$(cd "$(dirname "$app")" && pwd)/$(basename "$app")"
mkdir -p "$(dirname "$output")"
output="$(cd "$(dirname "$output")" && pwd)/$(basename "$output")"
if [[ -e "$output" ]]; then
  echo "Output already exists: $output (remove it or choose another path)" >&2
  exit 1
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/codemon-installer.XXXXXX")"
mount="$work/volume"
image="$work/staging.dmg"
attached=0
cleanup() {
  if [[ "$attached" == 1 ]]; then hdiutil detach "$mount" -quiet || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$work/content/.background" "$mount"
ditto "$app" "$work/content/Codemon.app"
# A disk image cannot carry a portable Finder custom icon on the downloaded file,
# but the mounted volume can display the app icon on every Mac.
ln -s /Applications "$work/content/Applications"
swift "$root/installer/background.swift" "$root/installer/caravan.png" "$work/content/.background/background.png"
# Leave space for Finder's layout metadata.
hdiutil create -quiet -volname Codemon -srcfolder "$work/content" -format UDRW -fs HFS+ -size "$(($(du -sk "$work/content" | cut -f1) / 1024 + 32))m" "$image"
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
attached=1
# Finder records the window layout and background in the image's .DS_Store.
osascript - "$mount" <<'APPLESCRIPT'
on run argv
  set volumePath to POSIX file (item 1 of argv) as alias
  tell application "Finder"
    tell folder volumePath
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set bounds of container window to {100, 100, 760, 540}
      set opts to icon view options of container window
      set arrangement of opts to not arranged
      set icon size of opts to 112
      set text size of opts to 13
      set background picture of opts to file ".background:background.png"
      set position of item "Codemon.app" to {180, 125}
      set position of item "Applications" to {480, 125}
      update without registering applications
      delay 2
      close
    end tell
  end tell
end run
APPLESCRIPT
cp "$root/Resources/AppIcon.icns" "$mount/.VolumeIcon.icns"
xcrun SetFile -a C "$mount"
sync
hdiutil detach "$mount" -quiet
attached=0
hdiutil convert "$image" -quiet -format UDZO -imagekey zlib-level=9 -o "$output"
echo "Created $output"
