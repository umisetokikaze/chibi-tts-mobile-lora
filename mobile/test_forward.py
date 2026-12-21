"""Compare the C++ stages with PyTorch: python mobile/test_forward.py CHECKPOINT."""

import argparse
import os
from pathlib import Path
import shlex
import subprocess
from tempfile import TemporaryDirectory

import numpy as np
import torch

from chibi_tts import infer
from chibi_tts.text import SYMBOL_TO_ID


DRIVER = r"""
#include "forward.h"

#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>

int main(int argc, char** argv) {
    try {
        std::ifstream file(argv[1], std::ios::binary);
        chibi::Weights weights;
        std::string name;
        size_t size;
        while (file >> name >> size) {
            file.get();
            auto& values = weights[name];
            values.resize(size);
            file.read(reinterpret_cast<char*>(values.data()), size * sizeof(float));
        }
        int voice, count, fixed;
        std::cin >> voice >> count >> fixed;
        std::vector<int> tokens(count), stress(count), durations(fixed ? count : 0);
        for (auto& row : {&tokens, &stress, &durations}) {
            for (auto& value : *row) std::cin >> value;
        }
        auto states = chibi::forward(weights, voice, tokens, stress, durations, argc != 3);
        if (argc == 3) {
            if (!states.acoustic.empty()) throw std::logic_error("decoder was not skipped");
            for (size_t i = 0; i < states.prediction.size(); i += 3) {
                states.prediction[i] += std::stof(argv[2]);
            }
            chibi::decode(weights, states);
        }
        for (int duration : states.durations) std::cout << duration << ' ';
        std::cout << '\n';
        for (const auto* row : {&states.prosody, &states.prediction, &states.acoustic}) {
            std::cout.write(reinterpret_cast<const char*>(row->data()), row->size() * sizeof(float));
        }
    } catch (const std::invalid_argument& error) {
        std::cerr << error.what() << '\n';
        return 2;
    }
}
"""


def compile_driver(folder):
    source = Path(__file__).resolve().parent
    driver = folder / "forward_test.cpp"
    driver.write_text(DRIVER)
    executable = folder / "forward_test"
    subprocess.run([*shlex.split(os.getenv("CXX", "c++")), "-std=c++17", "-O3", "-I", str(source),
                    source / "forward.cpp", driver, "-o", executable], check=True)
    return executable


def write_weights(model, folder):
    weights = folder / "weights"
    with weights.open("wb") as file:
        for name, tensor in model.state_dict().items():
            if not name.startswith("vocoder."):
                values = tensor.detach().numpy()
                file.write(f"{name} {values.size}\n".encode())
                file.write(values.tobytes())
    return weights


def run_cpp(executable, weights, voice, ids, stress, fixed=None, shift=None, check=True):
    args = [executable, weights]
    if shift is not None:
        args.append(str(shift))
    values = [voice, len(ids), int(fixed is not None), *ids, *stress, *(fixed or [])]
    return subprocess.run(args, input=" ".join(map(str, values)).encode(), capture_output=True, check=check)


@torch.inference_mode()
def check_parity(model, executable, weights, voice, ids, stress, fixed=None, shift=None):
    input_ids = torch.tensor([ids])
    voices = torch.tensor([voice])
    hidden, mask = model.encode(input_ids, torch.tensor([stress]), torch.tensor([len(ids)]), voices)
    expected_durations = model.predict_durations(hidden, mask, input_ids) if fixed is None else torch.tensor([fixed])
    frames, mask, _ = model.expand(hidden, expected_durations, mask, voices)
    prosody, prediction = infer.prosody(model, frames, mask, input_ids, expected_durations, 1.0)
    if shift is not None:
        prediction[..., 0] += shift
    acoustic = infer.acoustic(model, prosody, prediction, mask)

    run = run_cpp(executable, weights, voice, ids, stress, fixed, shift)
    durations, data = run.stdout.split(b"\n", 1)
    np.testing.assert_array_equal(np.fromstring(durations.decode(), dtype=int, sep=" "), expected_durations.numpy()[0])
    actual = np.frombuffer(data, dtype=np.float32)
    expected = torch.cat([x.flatten() for x in (prosody, prediction, acoustic)]).numpy()
    np.testing.assert_allclose(actual, expected, atol=7e-5, rtol=2e-5)
    print(f"voice={voice} frames={frames.shape[1]} max_abs_error={np.max(np.abs(actual - expected)):.3g}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    args = parser.parse_args()
    torch.set_num_threads(1)
    model = infer.load(args.checkpoint)
    ids = [SYMBOL_TO_ID[x] for x in ("<bos>", "k", "o", "<sp>", "w", "a", "_", "<eos>")]
    stress = [0, 1, 1, 0, 3, 3, 0, 0]
    with TemporaryDirectory() as temp:
        folder = Path(temp)
        executable = compile_driver(folder)
        weights = write_weights(model, folder)
        check_parity(model, executable, weights, 0, ids, stress)
        check_parity(model, executable, weights, 1, ids, stress, [12, 5, 17, 0, 4, 15, 0, 16], shift=0.25)
        check_parity(model, executable, weights, 0, [ids[2]], [stress[2]], [1])
        check_parity(model, executable, weights, 0, [ids[0], ids[2], ids[-1]], [0, stress[2], 0], [5, 790, 5])
        for duration in (0, -1, 801, 2**31 - 1):
            assert run_cpp(executable, weights, 0, [ids[2]], [stress[2]], [duration], check=False).returncode == 2


if __name__ == "__main__":
    main()
