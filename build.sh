#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=".build/Codemon.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp scripts/recap/template.html scripts/recap/recap.js scripts/recap/slideshow.js website/recap/catalog.js website/art/caravan.png website/fonts/jersey-10-latin-400-normal.woff2 website/fonts/plus-jakarta-sans-latin-wght-normal.woff2 website/fonts/LICENSE-jersey-10.txt website/fonts/LICENSE-plus-jakarta-sans.txt "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/Codemon" "$app/Contents/MacOS/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
