#!/bin/bash
# Runs the tests. Without Xcode, Swift Testing has to be pointed at the command line tools' copy.
set -euo pipefail
cd "$(dirname "$0")/.."
flags=()
tools="$(xcode-select -p)"
if [[ "$tools" == */CommandLineTools ]]; then
  frameworks="$tools/Library/Developer/Frameworks"
  libraries="$tools/Library/Developer/usr/lib"
  flags=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks"
         -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries")
fi
exec swift test --scratch-path .build/tests ${flags[@]+"${flags[@]}"} "$@"
