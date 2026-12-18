#!/bin/bash
# Offline checks for the production DSP. No microphone, device or app is opened.
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cpp=(clang++ -std=c++17 -I Sources/CenterFieldDSP/include)
frameworks=(-framework AudioToolbox -framework CoreAudio -framework Accelerate)
mix=(Sources/CenterFieldDSP/{Mix,Correlation}.cpp)

for check in room-clock clock rate room-load; do
    sources=("scripts/${check}-check.cpp")
    if [[ "$check" == room-load ]]; then sources+=("${mix[@]}"); fi
    "${cpp[@]}" -O3 "${sources[@]}" "${frameworks[@]}" -o "$dir/$check"
    "$dir/$check"
    if [[ "$check" == room-clock ]]; then "$dir/$check" --receiver-clock; fi
    if [[ "$check" == room-load ]]; then "$dir/$check" --paced; fi
done

for sanitizer in address thread; do
    echo "Switching active ports with -fsanitize=$sanitizer"
    "${cpp[@]}" -g -O1 -fno-omit-frame-pointer -fsanitize="$sanitizer" \
        scripts/port-switch-check.cpp "${mix[@]}" Sources/CenterFieldDSP/Port.cpp \
        "${frameworks[@]}" -o "$dir/$sanitizer"
    "$dir/$sanitizer"
done
