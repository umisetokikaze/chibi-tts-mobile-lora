# ちび音声ラボ

**ボイスメモ → 共有 → ちび音声ラボ → この録音で学習**

**インストール後は iPhone・iPad 単体で動きます。** 録音の変換、話者 LoRA の学習、固定例文の音声生成、モデルの統合はすべて端末内で行います。Mac への接続や推論サーバーは不要です。
学習前後の同じ例文を聴き比べ、LoRA または統合モデルを保存できます。録音を事前に「ファイル」に保存する手順は不要です。

[モデル同梱 Xcode 版](https://github.com/umisetokikaze/chibi-tts-mobile-lora/releases/download/ios-v1.1.0-beta.3/ChibiVoice-Xcode.zip) ·
[未署名 IPA](https://github.com/umisetokikaze/chibi-tts-mobile-lora/releases/download/ios-v1.1.0-beta.3/ChibiVoice-unsigned.ipa) ·
[学習前後の音声](https://github.com/umisetokikaze/chibi-tts-mobile-lora/releases/download/ios-v1.1.0-beta.3/previews.zip) ·
[リリースと検証範囲](https://github.com/umisetokikaze/chibi-tts-mobile-lora/releases/tag/ios-v1.1.0-beta.3) ·
[結果を報告する](https://github.com/umisetokikaze/chibi-tts-mobile-lora/issues/new?template=ios-device.yml)

[simulacra-inc/chibi-tts](https://github.com/simulacra-inc/chibi-tts/tree/862e58717ac5bc9373e6dd9b2f7b6172d6d095bf) を基に、
モバイル用の学習器とアプリを追加し、この README を改訂した非公式の実験版です。
コードと[公開モデル](https://huggingface.co/simulacra-inc/chibi-tts/tree/f1d97065f3bd87586e2af41aef24e9acc8569c95)は [Apache-2.0](LICENSE) です。

## GitHub Actions でビルドと動作確認

[直近の実行とダウンロード](https://github.com/umisetokikaze/chibi-tts-mobile-lora/actions/workflows/ios.yml) から実行を開き、Artifacts を確認します。ダウンロードには GitHub へのログインが必要です。

- **ChibiVoice-unsigned** は実機用 IPA です。インストールには本体と共有拡張の署名が必要です。
- **iOS-simulator-results** は合成音声での学習前後の WAV と検査結果です。シミュレーター内のアプリに音声を渡し、学習・試聴音声の生成・統合 ZIP を検査します。ボイスメモの共有メニュー操作と実機の性能は検査対象外です。

ビルドには GitHub の macOS ランナーにある Xcode を使います。Mac で生成するサンプルはテスト用の入力音声です。

## 手元の Mac から iPhone・iPad で試す

必要なものは Mac、Xcode、iOS / iPadOS 15 以降の実機です。**iPhone の実機動作は未確認です。**
[GitHub Actions の iPhone シミュレーター](https://github.com/umisetokikaze/chibi-tts-mobile-lora/actions/runs/50815938690) で、音声の取り込み、学習、試聴用 WAV と統合 ZIP の生成を確認しました。

1. Mac で ZIP を展開し、[Open-iOS.command](Open-iOS.command) を実行します。ターミナルを使う場合は、展開したフォルダで `bash Open-iOS.command` を実行します。
   モデル同梱版では取得不要です。ソース版の初回は Hugging Face から公開モデルを約18 MB 取得して検証し、テスト用の合成音声を作成します。Python は不要です。
2. Xcode が開いたら、PROJECT の Build Settings にある `CHIBI_BUNDLE_ID` を自分用の識別子に変更します。
   TARGETS の ChibiVoice と ChibiShare に同じ Team を指定し、ChibiVoice を実機で Run します。
3. 「ボイスメモ」の録音を1件（1〜60秒、推奨10〜30秒）共有し、「ちび音声ラボ」を選びます。共有先に見当たらないときは、アプリの列の「その他」を確認してください。
4. 「この録音で学習」を押して画面を開いたまま待ち、「学習前」「学習後」を再生します。
   **共有画面を閉じる前に**「LoRA を保存」「統合モデルを保存」を試してください。本体の前回の結果は残ります。

**自分の声を使わずに試すには**、Mac で生成された `Samples/mio-free.m4a` を実機に転送し、「ファイル」から共有します。
ベースを **yamato** にすると、合成音声 mio に合わせた変化を聴き比べられます。

[実機テスト用のフォーム](https://github.com/umisetokikaze/chibi-tts-mobile-lora/issues/new?template=ios-device.yml) から、成功・失敗のどちらも報告できます。
機種、OS、どこまで進めたかが参考になります。**公開 Issue に録音・学習結果・個人情報は添付しないでください。**

学習は端末内で行います。使用許可のある一人分の音声を選んでください。保存先にクラウドを選ぶと、そのサービスにファイルが渡ります。

## ビルドと確認

リポジトリ直下で実行します。未署名 IPA はそのままインストールできません。本体と共有拡張の両方に署名が必要です。

| 目的 | コマンド |
| --- | --- |
| モデルとテスト用音声を準備する | `bash Open-iOS.command --prepare-only` |
| Mac で未署名 IPA を作る | `bash Open-iOS.command --ipa` |
| モデル準備後、Mac で共有入力・録音変換と本体・拡張のビルドを検査する | `bash mobile/ios/check.sh` |
| モデル準備後、CLI と出力を比較する | `uv run python mobile/ios/tests/test_session.py mobile/ios/Model` |

プロジェクトは `mobile/ios/ChibiVoice.xcodeproj`、未署名 IPA の出力先は `mobile/ios/ChibiVoice-unsigned.ipa` です。
本体では「録音を選んで学習」または「例文で学習」を使えます。例文モードでは1文目から順に1〜4件の録音を選びます。
アプリ本体の直近の結果は、本体で次の学習に成功したときに置き換わります。

## 学習の仕組みと Android・CLI

対象モデルは chibi-tts-small v0.1.0 です。「自動」は録音の基本周波数の中央値からベースを選びます。
合わなければ yamato / mio を指定できます。Android 8 以降の ARM64 版では、録音を選び、アプリを閉じる前に結果を保存してください。

**CLI**　C++17 と Make でビルドできます。Termux では `pkg install clang make curl`。入力は 24 kHz、モノラル、PCM 16 bit WAV です。

```sh
mobile/fetch.sh chibi-tts-small
make -C mobile
mobile/chibi-lora train chibi-tts-small auto voice.safetensors speech.wav
mobile/chibi-lora preview chibi-tts-small voice.safetensors 5 after.wav
mobile/chibi-lora merge chibi-tts-small voice.safetensors personal
```

同じ文章で音色を合わせるには `mobile/chibi-lora prompts` の1番から順に1〜4文を別々に録ります。
`mobile/chibi-lora paired chibi-tts-small auto voice.safetensors 1.wav 2.wav 3.wav 4.wav` でフレームを時間整合して学習します。
5番は試聴用です。出力先には新しい名前を使います。

統合モデルは ZIP を展開したフォルダ、または `personal/` を通常のチェックポイントとして読み、学習結果に表示されたベース話者名で発声させます。
共有層が変わるため、元の話者には元のチェックポイントを使ってください。LoRA 単体はこの CLI の `preview` / `merge` で読み込めます。

学習では4文までの中間表現を一度だけ計算し、正則化付き低ランク回帰で `prosody_head`（基本周波数、rank 1）と
`vocoder.harmonic`・`vocoder.noise`（共通のスペクトル包絡補正、rank 4）に加える差分を求めます。
自由発話では有声部の平均スペクトル、例文モードでは時間整合した各フレームの差も使います。
教師音声の生成や逆伝播は不要です。読み方、発話速度、間の取り方はベースのままです。本人らしさや公式の `add-voice` と同等の品質は未検証です。

**Android のビルドと共通処理の検証**　Linux x86_64、JDK 21、Android SDK 35、Build Tools 35.0.0、NDK r27d、zip を使い、
`ANDROID_HOME` と `ANDROID_NDK_HOME` を設定します。下の APK は毎回異なる一時テスト鍵で署名されます。
更新時には結果を保存してから旧版をアンインストールしてください。

```sh
mobile/android/build.sh chibi-tts-small chibi-lora.apk
make -C mobile chibi-lora-android check-features
uv run python mobile/test_forward.py chibi-tts-small
uv run python mobile/test_vocoder.py chibi-tts-small
uv run python mobile/test_train.py chibi-tts-small
```

---

## 上流版 chibi-tts の使い方と出典

以下は上流の README です。ベンチマークは上流版の音声合成に関する測定です。

<p align="center"><img src="assets/banner.png" alt="chibi-tts" width="768"></p>

<p align="center">A small Japanese speech synthesizer: text in, 24 kHz speech out, with chibi-yomi deciding the readings and accents.</p>

<p align="center">
  <a href="#benchmarks">Benchmarks</a> · <a href="#install">Install</a> · <a href="#quick-start">Quick start</a> · <a href="#training">Training</a>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: Apache-2.0" src="assets/badges/license.svg"></a>
  <img alt="Parameters: 4.5M" src="assets/badges/parameters.svg">
  <img alt="Weights: 3.1 MB int4" src="assets/badges/weights.svg">
  <a href="https://github.com/simulacra-inc/chibi-runtime"><img alt="Runs in the browser with chibi-runtime" src="assets/badges/browser.svg"></a>
  <img alt="Python 3.11 or later" src="assets/badges/python.svg">
</p>

The weights are at [simulacra-inc/chibi-tts](https://huggingface.co/simulacra-inc/chibi-tts) on Hugging Face.

## Benchmarks

A phoneme recognizer listened, without the text, to chibi-tts and to its teacher saying the 191 held-out test sentences
of the training data (103 in yamato's voice, 88 in mio's), and the phonemes it heard were compared with chibi-yomi's
reading of each sentence. The speed is that of chibi-tts with chibi-yomi, both int4, in Chrome on an Apple M5, on one
thread.

<table><tr>
<td><img src="assets/benchmarks-quality.png" alt="Phoneme error rate of chibi-tts and its teacher" width="420"></td>
<td><img src="assets/benchmarks-speed.png" alt="Times faster than real time in the browser" width="420"></td>
</tr></table>

| | yamato | mio |
|---|---|---|
| Phoneme error rate, chibi-tts | 0.43% | 0.73% |
| Phoneme error rate, teacher | 0.67% | 1.29% |
| Times faster than real time, relaxed SIMD | 103.2× | 105.4× |
| Times faster than real time, SIMD | 47.2× | 48.7× |

chibi-tts says the reading it is given, while the teacher reads the text on its own. The SIMD row is for browsers
without relaxed SIMD. In the browser the voice model takes 10.3 MB of WebAssembly memory, and chibi-yomi 11.1 MB.

## Architecture

<p align="center"><img src="assets/architecture.png" alt="From text to 24 kHz speech in chibi-tts" width="900"></p>

chibi-tts cuts text into sentences, chibi-yomi reads each one into phonemes, each with a pitch value from 0 to 3, and a
fixed rule marks the devoiced vowels. In the voice model of 4.5 million parameters, a Transformer text encoder reads the
tokens, a duration predictor gives each token its frames of 256 samples, a prosody Transformer predicts the pitch,
voicing and energy of each frame, and an acoustic Transformer follows it. From its output, a source-filter vocoder sets
two filters for every frame: one shapes a pulse train at the predicted pitch, the other shapes noise, and their sum is
the speech. The voice's embedding joins the tokens and the frames, and the three Transformers are built from one block:
self-attention with rotary positions, a depthwise convolution and a feed-forward layer.

## Requirements

- Python 3.11 or later and [uv](https://docs.astral.sh/uv/). Speaking needs PyTorch, NumPy, soundfile, safetensors and
  [chibi-yomi](https://github.com/simulacra-inc/chibi-yomi) with its checkpoint and English word dictionary; a CPU is
  enough.
- Making data and training also need the `data` extra, and either [speech.cpp](https://github.com/nyosegawa/speech.cpp)
  to run the teacher on this computer or a [Modal](https://modal.com) account (the `modal` extra). `add-voice` on a
  computer without a GPU needs [irodori-cpu](https://github.com/nyosegawa/irodori-cpu) instead of speech.cpp.

## Install

```sh
git clone https://github.com/simulacra-inc/chibi-tts.git
cd chibi-tts
uv sync
```

## Quick start

A checkpoint is a folder with `model.safetensors` and `config.json`. The same text with the same seed gives the same
samples.

```python
from chibi_tts.infer import load, speak
from chibi_tts.text import reader

model = load("chibi-tts-small")
yomi = reader("chibi-yomi-base", "words.tsv")    # chibi-yomi's checkpoint and English word dictionary
wave, utterances = speak(model, yomi, "おはようございます。今日はいい天気ですね。", "yamato")   # or "mio"
```

## Command line

```sh
uv run chibi-tts speak --model chibi-tts-small --yomi chibi-yomi-base --yomi-words words.tsv \
    --voice mio --text "はじめまして。" --output hello.wav
```

The same command also has `prepare dataset`, `train`, `checkpoint`, `evaluate` and `add-voice`; `uv run chibi-tts --help`
lists them.

## Training

The teacher reads the sentences in each voice, a phoneme recognizer checks that each clip says its text, and the clips
that pass get their features and annotations. The published model learned from 16,144 clips of two voices; `train`
runs 100,000 steps, about 3.8 hours on one L40S. With `--modal`, `prepare dataset`, `train` and `add-voice` run on Modal
instead of this computer.

```sh
uv sync --extra data --extra modal
uv run chibi-tts prepare dataset --texts texts.jsonl --voice a=a.wav --voice b=b.wav \
    --yomi chibi-yomi-base --yomi-words words.tsv --output data/ab
uv run chibi-tts train --train data/ab/annotations/train.jsonl --validation data/ab/annotations/validation.jsonl \
    --output runs/ab --voices a,b --identity identity.json
uv run chibi-tts checkpoint runs/ab/last.pt runs/ab/model
```

`add-voice` adds a voice from 10 to 30 seconds of one speaker's recording that you may use: the teacher reads 700
sentences of the corpus in that voice, and the model learns it with clips of its own voices mixed in.
`--stop-after reference` stops after two sentences in the new voice, so that you can listen to it first.

`--base` is the folder of the model that gets the voice: its training state `last.pt`, its checkpoint `model/` and
clips of its own voices under `replay/`. The published model's is in its Hugging Face repository, 450 MB:

```sh
uv run hf download simulacra-inc/chibi-tts --include "base/*" --local-dir .
uv run chibi-tts add-voice --voice me --reference me.wav --base base/ --work work/me \
    --yomi chibi-yomi-base --yomi-words words.tsv
```

On a computer without a GPU, `--teacher irodori-cpu` has
[irodori-cpu](https://github.com/nyosegawa/irodori-cpu) read the sentences on the CPU with
Irodori-TTS v5-Small-MF at 4 steps, a faster model than the default teacher. irodori-cpu also fetches the model and
makes the voice file, so speech.cpp is not needed. On a 4-vCPU AMD EPYC 9B45 it speaks 2.7 seconds of speech per
second (irodori-cpu's README, 2026-12-13); `--teacher-precision int8` is about 2.7 times as fast on a CPU with
AVX512_VNNI. `--teacher-threads` sets its threads, and where the CPU time is capped below the CPUs the system reports,
fewer threads run faster.

To run a model you trained, or one with a voice you added, in the browser, convert it and load it with
[chibi-runtime](https://github.com/simulacra-inc/chibi-runtime#your-own-model).

## Acknowledgements

- The code began from [tiny-voca](https://github.com/n4ze3m/tiny-voca) (Apache-2.0) by Muhammed Nazeem (n4ze3m).
- The sentences the teacher reads (`src/chibi_tts/corpus/`) are synthetic data an LLM wrote for this project, under
  CC0 1.0.
- The teacher's speech comes from [Irodori-TTS v4.1-Small](https://huggingface.co/Aratako/Irodori-TTS-v4.1-Small) and
  its codec [Semantic-DACVAE-Japanese-32dim](https://huggingface.co/Aratako/Semantic-DACVAE-Japanese-32dim) by Aratako
  (MIT); the official output carries a SilentCipher watermark.
- [japanese-hubert-base-phoneme-ctc-v4](https://huggingface.co/prj-beatrice/japanese-hubert-base-phoneme-ctc-v4)
  (Apache-2.0) checks and aligns the clips, [torchfcpe](https://github.com/CNChTu/FCPE) (MIT) tracks their pitch, and
  [Qwen3-ASR-1.7B](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) (Apache-2.0) checked them a second time for misread
  words.
- The readings and accents of the training sentences come from [Haqumei](https://github.com/o24s/haqumei) 0.12.4
  (Apache-2.0; its dictionaries naist-jdic, UniDic and Open JTalk are under BSD-3-Clause).

## License

The code and the weights are under the Apache License 2.0 ([LICENSE](LICENSE)).
