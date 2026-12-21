#!/usr/bin/env bash
set -euo pipefail
base=$(realpath "${1:?pass the original checkpoint folder}")
apk=$(realpath -m "${2:-chibi-lora.apk}")
test ! -e "$apk" || { echo "Choose a new APK path" >&2; exit 1; }
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:?set ANDROID_HOME}
tools=${BUILD_TOOLS:-$sdk/build-tools/35.0.0}
jar=$sdk/platforms/android-35/android.jar
ndk=${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64
case ${ABI:-arm64-v8a} in
    arm64-v8a) arch=aarch64; ABI=arm64-v8a ;;
    x86_64) arch=x86_64 ;;
    *) echo "Unsupported ABI" >&2; exit 1 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{assets,lib/$ABI,classes}
(cd "$base" && sha256sum -c - <<'SUMS'
863f3fa6dce356eb328f31266a624e83976b74df57d5e5d703c78aba40eb9092  model.safetensors
e45b8c853a4b15a78cbabbbe1d7a8524c1f378fe33ead0d3528044b94651d52a  config.json
SUMS
)
cp "$base"/{config.json,model.safetensors} ../../LICENSE "$ndk/NOTICE" "$work/assets/"
"$ndk/bin/${arch}-linux-android26-clang++" -O3 -std=c++17 -Wall -Wextra -Werror -shared -fPIC \
    -static-libstdc++ -Wl,-z,max-page-size=16384,-z,defs -fvisibility=hidden -s bridge.cpp \
    ../{adapter,features,fit,forward,train,vocoder}.cpp -o "$work/lib/$ABI/libchibi.so"
java -m jdk.compiler/com.sun.tools.javac.Main -source 8 -target 8 -Xlint:-options -bootclasspath "$jar:$tools/core-lambda-stubs.jar" -encoding UTF-8 \
    -d "$work/classes" ./*.java
"$tools/d8" --min-api 26 --lib "$jar" --output "$work" "$work"/classes/local/chibi/voice/*.class
"$tools/aapt2" compile --dir res -o "$work/res.zip"
"$tools/aapt2" link -I "$jar" -A "$work/assets" --manifest AndroidManifest.xml -o "$work/base.apk" "$work/res.zip"
cd "$work"
zip -q base.apk classes.dex lib/$ABI/libchibi.so
"$tools/zipalign" -P 16 -f 4 base.apk aligned.apk
# This per-build test key is discarded. Use a separate signing workflow for updates or distribution.
keytool -genkeypair -keystore debug.p12 -alias debug -storepass android -keypass android \
    -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=Local Android Test" >/dev/null
"$tools/apksigner" sign --ks debug.p12 --ks-pass pass:android --v4-signing-enabled false --out signed.apk aligned.apk
"$tools/apksigner" verify --verbose signed.apk
"$tools/aapt2" dump permissions signed.apk
cp signed.apk "$apk"
