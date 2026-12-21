#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == --verify ]]; then
    cd "${2:?Pass a checkpoint directory after --verify}"
else
    dir=${1:-chibi-tts-small}
    url=https://huggingface.co/simulacra-inc/chibi-tts/resolve/f1d97065f3bd87586e2af41aef24e9acc8569c95
    mkdir "$dir"
    cd "$dir"
    for file in config.json model.safetensors; do
        curl -fLSs --retry 2 "$url/$file" -o "$file"
    done
fi
if [[ $(uname -s) == Darwin ]]; then
    check=(shasum -a 256)
else
    check=(sha256sum)
fi
"${check[@]}" -c - <<'SUMS'
863f3fa6dce356eb328f31266a624e83976b74df57d5e5d703c78aba40eb9092  model.safetensors
e45b8c853a4b15a78cbabbbe1d7a8524c1f378fe33ead0d3528044b94651d52a  config.json
SUMS
