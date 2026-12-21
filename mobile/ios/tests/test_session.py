"""Check iOS session outputs against the mobile CLI and the Python loader."""

import argparse
import os
from pathlib import Path
import shlex
import subprocess
import sys
from tempfile import TemporaryDirectory
import wave
from zipfile import ZIP_STORED, ZipFile

import torch

from chibi_tts.infer import load, utterance
from chibi_tts.text import SYMBOL_TO_ID


MOBILE = Path(__file__).resolve().parents[2]
DRIVER = r"""
#include "Session.h"

#include <cstdlib>
#include <exception>
#include <iostream>
#include <stdexcept>

int main(int argc, char** argv) {
    if (argc < 4) return 2;
    std::vector<std::string> inputs;
    for (int i = 4; i < argc; ++i) inputs.emplace_back(argv[i]);
    if (inputs.empty()) inputs.push_back(std::string(argv[2]) + "/input.wav");
    try {
        double previous = 0;
        const auto progress = [&](int stage, int completed, int total) {
            if (completed < 0 || completed >= total) throw std::runtime_error("invalid progress");
            const double current = stage + double(completed) / total;
            if (current <= previous) throw std::runtime_error("non-monotonic progress");
            previous = current;
            if (!completed) std::cout << "phase " << stage << '\n';
            if (completed && std::getenv("CHIBI_TEST_CANCEL")) throw std::runtime_error("cancelled");
        };
        const int voice = chibi::run_session(argv[1], argv[2], std::stoi(argv[3]), inputs, argc > 4, progress);
        std::cout << "selected " << voice << '\n';
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
"""


def compile_executables(folder):
    compiler = shlex.split(os.environ.get("CXX", "c++"))
    flags = ["-std=c++17", "-O3", "-Wall", "-Wextra", "-Wpedantic", "-Werror"]
    if sys.platform == "darwin":
        flags.extend(["-DCHIBI_USE_BLAS=1", "-framework", "Accelerate"])
    sources = [MOBILE / f"{stem}.cpp" for stem in ("adapter", "features", "fit", "forward", "train", "vocoder")]
    driver = folder / "session_driver.cpp"
    driver.write_text(DRIVER)
    session = folder / "session"
    cli = folder / "chibi-lora"
    subprocess.run([*compiler, *flags, "-I", MOBILE / "ios", driver, MOBILE / "ios" / "Session.cpp",
                    *sources, "-lz", "-o", session], check=True)
    subprocess.run([*compiler, *flags, MOBILE / "main.cpp", *sources, "-o", cli], check=True)
    return session, cli


def run(*args, returncode=0, cancel=False):
    env = {**os.environ, "CHIBI_TEST_CANCEL": "1"} if cancel else None
    result = subprocess.run(args, capture_output=True, text=True, env=env)
    assert result.returncode == returncode, (args, result.stdout, result.stderr)
    phases = [int(line.split()[1]) for line in result.stdout.splitlines() if line.startswith("phase ")]
    return result, phases


def wav_samples(path):
    with wave.open(str(path), "rb") as f:
        assert f.getparams()[:3] == (1, 2, 24000)
        assert f.getnframes() > 0
        return f.readframes(f.getnframes())


def write_wav(path, pcm):
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, 24000, 0, "NONE", "not compressed"))
        f.writeframes(pcm)


def check_session(session, cli, base, work, selection, expected_voice, recording, paired=()):
    work.mkdir()
    if not paired:
        write_wav(work / "input.wav", recording)
    result, phases = run(session, base, work, str(selection), *paired)
    assert phases == [1, 2, 3, 4]
    assert result.stdout.splitlines()[-1] == f"selected {expected_voice}"
    assert {item.name for item in work.iterdir()} == {
        "before.wav", "after.wav", "voice.safetensors", "chibi-voice.zip",
    } | (set() if paired else {"input.wav"})

    cli_output = work.parent / f"cli-{work.name}"
    cli_output.mkdir()
    voice = ("yamato", "mio")[expected_voice]
    adapter = cli_output / "voice.safetensors"
    run(cli, "paired" if paired else "train", base, "auto" if selection == -1 else voice,
        adapter, *(paired or [work / "input.wav"]))
    assert adapter.read_bytes() == (work / "voice.safetensors").read_bytes()
    run(cli, "preview", base, voice, "5", cli_output / "before.wav")
    run(cli, "preview", base, adapter, "5", cli_output / "after.wav")
    before, after = (wav_samples(work / name) for name in ("before.wav", "after.wav"))
    assert before != after and len(before) == len(after)
    for name in ("before.wav", "after.wav"):
        assert (work / name).read_bytes() == (cli_output / name).read_bytes(), name

    merged = cli_output / "model"
    run(cli, "merge", base, adapter, merged)
    extracted = work.parent / f"extracted-{work.name}"
    with ZipFile(work / "chibi-voice.zip") as archive:
        assert archive.namelist() == ["model.safetensors", "config.json", "LICENSE"]
        assert all(entry.compress_type == ZIP_STORED for entry in archive.infolist())
        assert archive.testzip() is None
        archive.extractall(extracted)
    assert (extracted / "LICENSE").read_bytes() == (base / "LICENSE").read_bytes()
    for name in ("model.safetensors", "config.json"):
        assert (extracted / name).read_bytes() == (merged / name).read_bytes(), name

    model = load(extracted)
    ids = [SYMBOL_TO_ID[s] for s in "<bos> a k a i <sp> h a n a _ <eos>".split()]
    audio, _ = utterance(model, ids, [0, 1, 2, 2, 2, 0, 1, 1, 2, 2, 0, 0], voice)
    assert torch.isfinite(audio).all() and 0.01 < float(audio.abs().max()) < 5
    print(f"selection={selection} voice={voice} paired={len(paired)}: CLI outputs match and extracted model synthesizes")


def check(checkpoint, folder):
    base = folder / "checkpoint"
    base.mkdir()
    for name in ("model.safetensors", "config.json"):
        (base / name).symlink_to(checkpoint.resolve() / name)
    (base / "LICENSE").symlink_to(MOBILE.parent / "LICENSE")

    session, cli = compile_executables(folder)
    clips = []
    for prompt in range(1, 5):
        path = folder / f"reference-{prompt}.wav"
        run(cli, "preview", base, "mio", str(prompt), path)
        clips.append(wav_samples(path))
    recording = b"".join(clips)
    for selection, expected_voice in ((-1, 1), (0, 0)):
        check_session(session, cli, base, folder / f"session-{selection}", selection, expected_voice, recording)

    paths = [folder / f"reference-{i}.wav" for i in range(1, 5)]
    for n in (1, 4):
        check_session(session, cli, base, folder / f"paired-{n}", 0, 0, None, paths[:n])

    bad = folder / "bad-recording"
    bad.mkdir()
    write_wav(bad / "input.wav", bytes(24000 * 2))
    _, phases = run(session, base, bad, "-1", returncode=1)
    assert phases == [1, 2]
    _, phases = run(session, base, bad, "2", returncode=1)
    assert phases == []
    run(session, base, bad, "-1", *paths, paths[0], returncode=1)
    assert {item.name for item in bad.iterdir()} == {"input.wav"}
    write_wav(bad / "input.wav", recording)
    failure, phases = run(session, base, bad, "-1", returncode=1, cancel=True)
    assert phases == [1, 2] and "cancelled" in failure.stderr
    assert {item.name for item in bad.iterdir()} == {"input.wav"}
    print("silence, invalid selections and mid-training cancellation produce no exports")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    args = parser.parse_args()
    torch.set_num_threads(1)
    with TemporaryDirectory() as temp:
        check(args.checkpoint, Path(temp))
