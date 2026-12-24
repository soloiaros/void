#!/bin/bash
# Builds build/Void.app.
# Signs for this Mac only by default. Set SIGN_IDENTITY to a "Developer ID Application" certificate to sign for other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Void
app="build/Void.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Void" "$app/Contents/MacOS/Void"
cp Support/Info.plist "$app/Contents/Info.plist"

icons="build/Void.iconset"
rm -rf "$icons"; mkdir -p "$icons"
"$app/Contents/MacOS/Void" --render-icon build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Void.icns"
rm -rf "$icons"

codesign --force --options runtime --entitlements Support/Void.entitlements --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
