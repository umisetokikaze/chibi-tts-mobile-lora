"""End-to-end checks with the released weights and its two synthetic voices."""
import argparse
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import soundfile as sf
import torch
from safetensors import safe_open
from chibi_tts.infer import load, utterance
from chibi_tts.text import SYMBOL_TO_ID


def profile(path):
    x, sr = sf.read(path)
    assert sr == 24000 and x.ndim == 1 and np.isfinite(x).all() and abs(x).max() > .01
    frames = np.lib.stride_tricks.sliding_window_view(x, 1024)[::256]
    norm = np.linalg.norm(frames, axis=1)
    frames = frames[norm > norm.max() * .15]
    power = abs(np.fft.rfft(frames * np.hanning(1024)))[:, :512] ** 2
    db = 10 * np.log10(power.reshape(len(power), 32, 16).mean(-1) + 1e-6).mean(0)
    return db - db.mean()


def check_merge(base, folder, path, voice):
    adapted = load(folder)
    with safe_open(path, framework="pt") as f:
        assert f.metadata()["voice"] == voice and float(f.metadata()["scale"]) == 1
        for name, value in base.state_dict().items():
            prefix = name.removesuffix(".weight")
            if prefix in ("prosody_head", "vocoder.harmonic", "vocoder.noise") and name.endswith(".weight"):
                delta = f.get_tensor(prefix + ".lora_B.weight") @ f.get_tensor(prefix + ".lora_A.weight")
                assert delta.norm() > 0
                value = value + delta
            torch.testing.assert_close(adapted.state_dict()[name], value, rtol=1e-5, atol=1e-6)
    tokens = [SYMBOL_TO_ID[s] for s in "<bos> a k a i <sp> h a n a _ <eos>".split()]
    wave, _ = utterance(adapted, tokens, [0, 1, 2, 2, 2, 0, 1, 1, 2, 2, 0, 0], voice)
    assert torch.isfinite(wave).all() and .01 < float(wave.abs().max()) < 5


def check(exe, base, tmp):
    def run(cmd, *args, fails=False):
        p = subprocess.run([exe, cmd, base, *args], capture_output=True, text=True)
        assert p.returncode == int(fails), (cmd, p.stdout, p.stderr)
        if not fails and cmd in ("paired", "train"):
            print(p.stdout.strip(), p.stderr.strip())
        return p

    model = load(base)
    for voice in model.config.voices:
        for i in range(1, 6):
            run("preview", voice, str(i), tmp / f"{voice}{i}.wav")
    for source, target in (("yamato", "mio"), ("mio", "yamato")):
        clips = [tmp / f"{target}{i}.wav" for i in range(1, 5)]
        combined = tmp / f"{target}.wav"
        sf.write(combined, np.concatenate([sf.read(p)[0] for p in clips]), 24000)
        ref = profile(tmp / f"{target}5.wav")
        before = np.mean((profile(tmp / f"{source}5.wav") - ref)**2)**.5
        for mode in ("paired", "train"):
            name = source + "-" + mode
            adapter = tmp / (name + ".safetensors")
            run(mode, source, adapter, *(clips if mode == "paired" else [combined]))
            assert adapter.stat().st_size < 12000
            out = tmp / (name + ".wav")
            run("preview", adapter, "5", out)
            after = np.mean((profile(out) - ref)**2)**.5
            print(f"{name} -> {target}, held-out spectral RMSE {before:.3f} -> {after:.3f} dB")
            assert after < before
            run("merge", adapter, tmp / name)
            check_merge(model, tmp / name, adapter, source)
            run("merge", adapter, tmp / name, fails=True)
            run("preview", adapter, "5", out, fails=True)
            corrupted = tmp / "bad.safetensors"
            corrupted.write_bytes(adapter.read_bytes()[:-4] + b"nan!")
            run("preview", corrupted, "5", tmp / "bad.wav", fails=True)
    silent = tmp / "silence.wav"
    sf.write(silent, np.zeros(24000), 24000)
    run("train", "auto", tmp / "bad-output", silent, fails=True)
    run("paired", "auto", tmp / "bad-output", *([silent]*5), fails=True)
    assert not (tmp / "bad-output").exists()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("base", type=Path)
    parser.add_argument("--exe", type=Path, default=Path(__file__).with_name("chibi-lora"))
    args = parser.parse_args()
    torch.set_num_threads(1)
    with tempfile.TemporaryDirectory() as folder:
        check(args.exe, args.base, Path(folder))
