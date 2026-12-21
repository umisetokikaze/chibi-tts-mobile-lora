#!/usr/bin/env bash
# Run Apple's audio and sharing APIs, then build both device targets without a signing team.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -O3 -Wall -Wextra \
    -framework Foundation -framework CoreFoundation -framework AudioToolbox \
    Recording.mm tests/RecordingTests.mm ../features.cpp -o "$work/check-recordings"
"$work/check-recordings"
xcrun --sdk macosx clang -fobjc-arc -fblocks -O3 -Wall -Wextra -c Incoming.m -o "$work/Incoming.o"
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -fblocks -O3 -Wall -Wextra \
    -framework Foundation -framework CoreFoundation -framework AudioToolbox -framework UniformTypeIdentifiers \
    "$work/Incoming.o" Recording.mm tests/IncomingTests.mm -o "$work/check-incoming"
"$work/check-incoming"
bash build.sh --check
