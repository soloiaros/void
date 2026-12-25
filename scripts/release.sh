#!/bin/bash
# Publishes a version on GitHub for people to download, from main:
#   scripts/release.sh 1.0-beta.2 notes.md
# DRY_RUN=1 makes and checks build/release/Void.dmg without publishing anything.
# The download is signed ad hoc, never with the certificate in .signing-identity: that one's name includes an email address.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "Not released: $1" >&2; exit 1; }
version="${1:?which version, such as 1.0-beta.2}"
notes="${2:?a file that says what is new}"
tag="v$version"
[[ -s "$notes" ]] || fail "$notes is empty or missing"
[[ -z "$(git status --porcelain)" ]] || fail "there are changes that aren't committed"
if [[ -z "${DRY_RUN:-}" ]]; then
  git fetch -q origin main --tags
  [[ "$(git branch --show-current)" == main ]] || fail "this isn't main"
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main isn't the same on GitHub"
  [[ -z "$(git tag -l "$tag")" ]] || fail "$tag is already there"
fi

scripts/test.sh
export OUT=build/release SIGN_IDENTITY=- CPUS="arm64 x86_64"
scripts/build-dmg.sh

app="$OUT/Void.app"
if codesign -dvv "$app" 2>&1 | grep -q '^Authority='; then fail "it is signed with a certificate, which has a name in it"; fi
if grep -rqaF -e "$HOME" -e "$(id -un)" "$app"; then fail "it holds the name of this Mac's user"; fi
[[ "$(lipo -archs "$app/Contents/MacOS/Void" | xargs -n1 | sort | xargs)" == "arm64 x86_64" ]] || fail "it doesn't run on both kinds of Mac"
[[ -z "${DRY_RUN:-}" ]] || { echo "Ready: $OUT/Void.dmg"; exit 0; }

title="Void ${version/-beta./ beta }"
kind=()
[[ "$version" != *-* ]] || kind=(--prerelease)
gh release create "$tag" "$OUT/Void.dmg" --target "$(git rev-parse HEAD)" --title "$title" --notes-file "$notes" ${kind[@]+"${kind[@]}"}
git fetch -q origin --tags
