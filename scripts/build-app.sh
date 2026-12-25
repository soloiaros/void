#!/bin/bash
# Builds build/Void.app.
# Signs with the certificate whose fingerprint is in .signing-identity, so macOS keeps Void's permissions from one build to the next.
# SIGN_IDENTITY overrides it. With neither, the app is signed ad hoc and every rebuild has to be allowed again.
# OUT is the folder to build in, instead of build. CPUS="arm64 x86_64" makes one app for both kinds of Mac.
# Versions for other people are made by scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${SIGN_IDENTITY:-$(cat .signing-identity 2>/dev/null || true)}"
out="${OUT:-build}"
binaries=()
for cpu in ${CPUS:-$(uname -m)}; do
  options=(-c release --product Void)
  # Kept apart, or the two would undo each other's work on every build.
  [[ "$cpu" == "$(uname -m)" ]] || options+=(--triple "$cpu-apple-macosx14.0" --scratch-path ".build/$cpu")
  swift build "${options[@]}"
  binaries+=("$(swift build "${options[@]}" --show-bin-path)/Void")
done
app="$out/Void.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Void"
# Leaves out the notes for debuggers. They list where every source file is on this Mac, user name included.
strip -S "$app/Contents/MacOS/Void"
cp Support/Info.plist "$app/Contents/Info.plist"
# Names the build, so copied shader settings say where they came from. A plus means it had changes that weren't committed.
if commit="$(git rev-parse --short HEAD 2>/dev/null)"; then
  [[ -z "$(git status --porcelain -- Sources Package.swift Support)" ]] || commit+="+"
  plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD)" "$app/Contents/Info.plist"
  plutil -insert VoidCommit -string "$commit" "$app/Contents/Info.plist"
fi

icons="$out/Void.iconset"
rm -rf "$icons"; mkdir -p "$icons"
"$app/Contents/MacOS/Void" --render-icon "$out/icon.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$out/icon.png" --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$out/icon.png" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Void.icns"
rm -rf "$icons"

codesign --force --options runtime --entitlements Support/Void.entitlements --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
[[ -n "$identity" && "$identity" != - ]] || identity="ad hoc"
echo "Built $app, signed $identity"
