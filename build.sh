#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=".build/Codemon.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/Codemon" "$app/Contents/MacOS/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
