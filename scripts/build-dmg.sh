#!/bin/bash
# Builds build/Void.dmg: a fresh app, and an install window whose Applications folder is the void, drawn by that same app.
# SKIP_APP=1 packs the build/Void.app that is already there.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -n "${SKIP_APP:-}" ]] || scripts/build-app.sh
work="$(mktemp -d)"
volume="$work/mount"
trap 'hdiutil detach "$volume" -quiet -force 2>/dev/null || true; rm -rf "$work"' EXIT

build/Void.app/Contents/MacOS/Void --render-install "$work"
tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" -out "$work/background.tiff" 2>/dev/null
clang -fobjc-arc -framework Cocoa -o "$work/layout" scripts/dmg-layout.m

hdiutil create -quiet -size 60m -fs HFS+ -volname Void "$work/draft.dmg"
mkdir "$volume"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$volume" "$work/draft.dmg"
ditto build/Void.app "$volume/Void.app"
cp "$work/background.tiff" "$volume/.background.tiff"
"$work/layout" "$volume" "$work/void.png"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
hdiutil detach -quiet "$volume"
rm -f build/Void.dmg
hdiutil convert -quiet "$work/draft.dmg" -format UDZO -imagekey zlib-level=9 -o build/Void.dmg

identity="${SIGN_IDENTITY:-$(cat .signing-identity 2>/dev/null || true)}"
[[ -z "$identity" ]] || codesign --force --sign "$identity" build/Void.dmg
hdiutil verify -quiet build/Void.dmg
echo "Built build/Void.dmg ($(du -h build/Void.dmg | cut -f1 | tr -d ' '))"
