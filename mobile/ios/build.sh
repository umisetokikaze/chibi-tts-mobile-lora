#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:---ipa}
case "$mode" in
    --ipa|--check) ;;
    *) echo 'Usage: bash build.sh [--ipa|--check]' >&2; exit 2 ;;
esac
target="$PWD/ChibiVoice-unsigned.ipa"
if [[ "$mode" == --ipa && ( -e "$target" || -L "$target" ) ]]; then
    echo 'ChibiVoice-unsigned.ipa が既にあります。移動してから再実行してください。' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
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

if [[ "$mode" == --ipa ]]; then
    mkdir "$work/Payload"
    cp -R "$app" "$work/Payload/"
    (cd "$work" && zip -qry unsigned.ipa Payload && unzip -tq unsigned.ipa)
    mv -n "$work/unsigned.ipa" "$target"
    test ! -f "$work/unsigned.ipa"
    echo "未署名 IPA を作成しました。$target"
fi
