#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-open}
case "$mode" in
    open|--prepare-only|--ipa) ;;
    *) echo 'Usage: bash Open-iOS.command [--prepare-only|--ipa]' >&2; exit 2 ;;
esac
os=$(uname -s)
if [[ "$mode" != --prepare-only ]]; then
    if [[ "$os" != Darwin ]] || ! xcrun --find xcodebuild >/dev/null; then
        echo 'Mac に Xcode をインストールしてから実行してください。' >&2
        exit 1
    fi
fi

# Stage downloads next to the model so a failed transfer cannot leave a partial checkpoint.
work=$(mktemp -d "$PWD/mobile/ios/.prepare.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
model=mobile/ios/Model
if [[ -e "$model" ]]; then
    echo '同梱モデルを確認します。'
    bash mobile/fetch.sh --verify "$model"
else
    echo 'Hugging Face から公開モデルを取得して検証します（約18 MB）。'
    bash mobile/fetch.sh "$work/model"
    [[ ! -e "$model" ]] || exit 1
    mv "$work/model" "$model"
fi

if [[ "$mode" == --ipa ]]; then
    bash mobile/ios/build.sh --ipa
    exit 0
fi

if [[ ! -e Samples ]]; then
    echo 'テスト用の合成音声を作成します。'
    mkdir "$work/Samples"
    "${CXX:-c++}" -O3 -std=c++17 mobile/ios/tools/samples.cpp \
        mobile/adapter.cpp mobile/forward.cpp mobile/vocoder.cpp -o "$work/samples-tool"
    "$work/samples-tool" "$model" "$work/Samples"
    if [[ "$os" == Darwin ]]; then
        afconvert -f m4af -d aac@44100 -b 96000 "$work/Samples/mio-free.wav" "$work/Samples/mio-free.m4a"
    fi
    [[ ! -e Samples ]] || exit 1
    mv "$work/Samples" Samples
elif [[ ! -s Samples/mio-free.wav && ! -s Samples/mio-free.m4a ]]; then
    echo '既存の Samples を上書きできません。別の場所に ZIP を展開してください。' >&2
    exit 1
fi

echo 'テスト用音声は Samples にあります。'
if [[ "$mode" == open ]]; then
    echo 'CHIBI_BUNDLE_ID を変更し、ChibiVoice と ChibiShare で同じ Team を選びます。'
    open Samples
    open mobile/ios/ChibiVoice.xcodeproj
fi
