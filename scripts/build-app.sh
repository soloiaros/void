#!/bin/bash
# Builds build/Void.app.
# Signs with the certificate whose fingerprint is in .signing-identity, so macOS keeps Void's permissions from one build to the next.
# SIGN_IDENTITY overrides it. With neither, the app is signed ad hoc and every rebuild has to be allowed again.
# Giving the app to other Macs takes a "Developer ID Application" certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${SIGN_IDENTITY:-$(cat .signing-identity 2>/dev/null || true)}"
swift build -c release --product Void
app="build/Void.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Void" "$app/Contents/MacOS/Void"
cp Support/Info.plist "$app/Contents/Info.plist"
# Names the build, so copied shader settings say where they came from. A plus means it had changes that weren't committed.
if commit="$(git rev-parse --short HEAD 2>/dev/null)"; then
  [[ -z "$(git status --porcelain -- Sources Package.swift Support)" ]] || commit+="+"
  plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD)" "$app/Contents/Info.plist"
  plutil -insert VoidCommit -string "$commit" "$app/Contents/Info.plist"
fi

icons="build/Void.iconset"
rm -rf "$icons"; mkdir -p "$icons"
"$app/Contents/MacOS/Void" --render-icon build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Void.icns"
rm -rf "$icons"

codesign --force --options runtime --entitlements Support/Void.entitlements --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app, signed ${identity:-ad hoc}"
