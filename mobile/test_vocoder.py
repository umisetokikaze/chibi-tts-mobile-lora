"""Compare the native vocoder with PyTorch: python mobile/test_vocoder.py CHECKPOINT."""

import argparse
import os
from pathlib import Path
import shlex
import struct
import subprocess
from tempfile import TemporaryDirectory

import numpy as np
import torch

from chibi_tts.infer import fade_edges, load, phase_field, synthesize, vocode
from chibi_tts.text import BOS, EOS, SYMBOL_TO_ID


DRIVER = r"""
#include "vocoder.h"

#include <cstdint>
#include <iostream>
#include <numeric>
#include <stdexcept>

void read(void* data, std::size_t bytes) {
    if (!std::cin.read(static_cast<char*>(data), bytes))
        throw std::runtime_error("incomplete vocoder test input");
}

chibi::Vec read_floats(std::size_t count) {
    chibi::Vec values(count);
    read(values.data(), count * sizeof(float));
    return values;
}

int main() {
    std::int32_t voice, tokens;
    read(&voice, sizeof(voice));
    read(&tokens, sizeof(tokens));
    chibi::States states;
    for (int token = 0; token < tokens; ++token) {
        std::int32_t duration;
        read(&duration, sizeof(duration));
        states.durations.push_back(duration);
    }
    const int frames = std::accumulate(states.durations.begin(), states.durations.end(), 0);
    states.prediction = read_floats(frames * 3);
    states.acoustic = read_floats(frames * 192);
    chibi::Weights weights;
    weights["vocoder.harmonic.weight"] = read_floats(98 * 192);
    weights["vocoder.harmonic.bias"] = read_floats(98);
    weights["vocoder.noise.weight"] = read_floats(36 * 192);
    weights["vocoder.noise.bias"] = read_floats(36);
    const auto wave = chibi::vocode(weights, voice, states);
    if (wave != chibi::vocode(weights, voice, states))
        throw std::runtime_error("the vocoder must be deterministic");
    std::cout.write(reinterpret_cast<const char*>(wave.data()), wave.size() * sizeof(float));
}
"""


def normal_noise(seed, shape):
    """Recreate the native Box–Muller stream from NumPy's MT19937 words."""
    count = int(np.prod(shape))
    words = np.random.RandomState(seed).randint(0, 2**32, ((count + 1) // 2, 2), dtype=np.uint32)
    uniform = (words.astype(np.float64) + 0.5) / 2**32
    radius = np.sqrt(-2 * np.log(uniform[:, 0]))
    angle = (2 * np.pi) * uniform[:, 1]
    pairs = np.stack((radius * np.cos(angle), radius * np.sin(angle)), axis=1)
    return torch.from_numpy(pairs.flatten()[:count].astype(np.float32).reshape(shape))


def native_wave(driver, model, voice, out):
    state_dict = model.state_dict()
    durations = out["durations"][0].numpy().astype("<i4")
    blob = [struct.pack("<ii", voice, len(durations)), durations.tobytes()]
    for tensor in (
        out["prosody"], out["acoustic"],
        state_dict["vocoder.harmonic.weight"], state_dict["vocoder.harmonic.bias"],
        state_dict["vocoder.noise.weight"], state_dict["vocoder.noise.bias"],
    ):
        blob.append(tensor.numpy().astype("<f4", copy=False).tobytes())
    raw = subprocess.run([driver], input=b"".join(blob), capture_output=True, check=True).stdout
    return torch.from_numpy(np.frombuffer(raw, dtype="<f4").copy())


def rms(x):
    return float(x.square().mean().sqrt())


@torch.inference_mode()
def compare(driver, model, voice, symbols, accents, durations=None):
    config = model.config
    ids = torch.tensor([[SYMBOL_TO_ID[symbol] for symbol in symbols]])
    lengths = torch.tensor([len(symbols)])
    fixed = None if durations is None else torch.tensor([durations])
    out = synthesize(model, ids, torch.tensor([accents]), torch.tensor([voice]), lengths, fixed_durations=fixed)
    frames = int(out["frame_lengths"][0])
    noise = normal_noise(0, (1, frames * config.hop))
    phase = None
    if config.phase_noise[voice]:
        steps = config.hop // config.synth_hop * frames + 3
        white = normal_noise(104729, (1, steps + 2 * config.phase_noise_smooth, config.synth_fft // 2 + 1))
        phase = phase_field(white, torch.tensor([config.phase_noise[voice]]), config)
    expected = vocode(model, out["acoustic"], out["prosody"], out["frame_lengths"], 0, noise, phase)
    expected = fade_edges(model, expected, ids, lengths, out["durations"], out["frame_lengths"])[0]
    actual = native_wave(driver, model, voice, out)
    assert actual.shape == expected.shape and actual.numel() == frames * config.hop
    assert torch.isfinite(actual).all() and rms(actual) > 0
    assert torch.equal(actual[expected == 0], expected[expected == 0]), "edge silence differs"
    error = rms(actual - expected) / rms(expected)
    stock_rms = rms(out["wave"][0])
    print(f"{config.voices[voice]} {frames:3} frames: relative RMS error {error:.6g}, "
          f"peak error {(actual - expected).abs().max():.6g}, "
          f"RMS native {rms(actual):.4f}, default PyTorch {stock_rms:.4f}")
    assert error < 0.002, f"vocoder wave diverged (relative RMS error {error:g})"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    args = parser.parse_args()
    torch.set_num_threads(1)
    model = load(args.checkpoint)
    mobile = Path(__file__).resolve().parent
    with TemporaryDirectory() as directory:
        driver = Path(directory) / "vocoder-test"
        subprocess.run([
            *shlex.split(os.environ.get("CXX", "c++")), "-std=c++17", "-O3", "-I", str(mobile),
            str(mobile / "vocoder.cpp"), "-x", "c++", "-", "-o", str(driver),
        ], input=DRIVER, text=True, check=True)
        for voice in range(len(model.config.voices)):
            compare(driver, model, voice, [BOS, "k", "o", "N", "n", "i", "ch", "i", "w", "a", "_", EOS],
                    [0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0])
            compare(driver, model, voice, [BOS, "a", "i", EOS], [0, 0, 1, 0], [0, 1, 1, 0])


if __name__ == "__main__":
    main()
