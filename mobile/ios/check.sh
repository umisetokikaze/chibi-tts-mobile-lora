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
xcodebuild -project ChibiVoice.xcodeproj -scheme ChibiVoice -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$work" CODE_SIGNING_ALLOWED=NO build
app="$work/Build/Products/Release-iphoneos/ChibiVoice.app"
share="$app/PlugIns/ChibiShare.appex"
read_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }
for bundle in "$app" "$share"; do
    plutil -lint "$bundle/Info.plist" "$bundle/PrivacyInfo.xcprivacy"
    for item in config.json model.safetensors; do cmp "Model/$item" "$bundle/$item"; done
    cmp ../../LICENSE "$bundle/LICENSE"
    xcrun lipo "$bundle/$(read_key "$bundle" CFBundleExecutable)" -verify_arch arm64
done
test "$(read_key "$share" CFBundleIdentifier)" = "$(read_key "$app" CFBundleIdentifier).ChibiShare"
test "$(read_key "$share" NSExtension:NSExtensionPointIdentifier)" = com.apple.share-services
for key in CFBundleVersion CFBundleShortVersionString; do
    test "$(read_key "$share" "$key")" = "$(read_key "$app" "$key")"
done
