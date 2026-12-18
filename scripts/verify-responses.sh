#!/bin/bash
# Pass a directory of BBC R&D impulse responses or the original Aachen AIR archive.
set -euo pipefail
height=false
if [[ $# == 2 && "$1" == "--height" && -d "$2" ]]; then height=true; shift; fi
[[ $# == 1 && ( -d "$1" || -f "$1" ) ]] || { echo "Usage: $0 [--height] path-to-ssr-files-or-air-zip" >&2; exit 2; }
responses="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
printf 'module CenterFieldDSP { umbrella header "%s/Sources/CenterFieldDSP/include/CenterFieldDSP.h" export * }\n' \
    "$PWD" > "$dir/module.modulemap"
for part in Mix Port Correlation; do
    clang++ -O3 -std=c++17 -I Sources/CenterFieldDSP/include -c "Sources/CenterFieldDSP/$part.cpp" -o "$dir/$part.o"
done
swiftc -swift-version 6 -O -whole-module-optimization -parse-as-library -I "$dir" -module-name RoomCheck \
    Sources/CenterFieldCore/*.swift scripts/room-response-check.swift "$dir"/*.o \
    -lc++ -framework Accelerate -framework AudioToolbox -framework CoreAudio -framework AppKit -o "$dir/check"
if $height; then
    "$dir/check" --height "$responses"
elif [[ -d "$responses" ]]; then
    "$dir/check" "$responses"
else
    python3 scripts/prepare-air-responses.py "$responses" "$dir/air"
    "$dir/check" --air "$dir/air"
fi
