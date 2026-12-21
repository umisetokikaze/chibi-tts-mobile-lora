#include "audio_features.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <random>
#include <stdexcept>
#include <vector>

namespace {

constexpr int sample_rate = 24000;
constexpr int hop = 256;
constexpr int bins = 513;
constexpr double pi = 3.14159265358979323846;

void require(bool valid, const char* message) {
    if (!valid) {
        throw std::runtime_error(message);
    }
}

std::vector<float> tone(double hz, int length) {
    std::vector<float> wave(length);
    for (int i = 0; i < length; ++i) {
        wave[i] = float(0.5 * std::sin(2 * pi * hz * i / sample_rate));
    }
    return wave;
}

void write_little(std::ofstream& file, std::uint32_t value, int size) {
    for (int i = 0; i < size; ++i) {
        file.put(char((value >> (i * 8)) & 255));
    }
}

void write_wav(const std::filesystem::path& path, const std::vector<float>& wave, std::uint32_t rate = sample_rate,
               std::uint16_t channels = 1, bool extensible = false) {
    std::ofstream file(path, std::ios::binary);
    const std::uint32_t data_size = 2 * std::uint32_t(wave.size());
    const std::uint32_t format_size = extensible ? 40 : 16;
    file.write("RIFF", 4);
    write_little(file, 30 + format_size + data_size, 4);
    file.write("WAVEJUNK", 8);
    write_little(file, 1, 4);
    file.write("x\0", 2);
    file.write("fmt ", 4);
    write_little(file, format_size, 4);
    write_little(file, extensible ? 0xfffe : 1, 2);
    write_little(file, channels, 2);
    write_little(file, rate, 4);
    write_little(file, 2 * channels * rate, 4);
    write_little(file, 2 * channels, 2);
    write_little(file, 16, 2);
    if (extensible) {
        write_little(file, 22, 2);
        write_little(file, 16, 2);
        write_little(file, 4, 4);
        file.write("\x01\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xaa\x00\x38\x9b\x71", 16);
    }
    file.write("data", 4);
    write_little(file, data_size, 4);
    for (float sample : wave) {
        write_little(file, std::uint16_t(std::lround(sample * 32768)), 2);
    }
    file.close();
    require(bool(file), "could not write test WAV");
}

void check_wav_rejected(const std::filesystem::path& path) {
    try {
        chibi::analyze(path.string());
    } catch (const std::runtime_error&) {
        return;
    }
    throw std::runtime_error("invalid WAV was accepted");
}

struct TempDirectory {
    const std::filesystem::path path = std::filesystem::temp_directory_path() /
        ("chibi-test-features-" +
         std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));

    TempDirectory() {
        require(std::filesystem::create_directory(path), "could not create test directory");
    }

    ~TempDirectory() {
        std::error_code error;
        std::filesystem::remove_all(path, error);
    }
};

void check_tone(const chibi::Features& features) {
    constexpr int frame = 10;
    constexpr int tone_bin = 16;
    const auto first = features.logmag.begin() + frame * bins;
    require(std::max_element(first, first + bins) - first == tone_bin, "spectrum peaks at the wrong frequency");
    const double amplitude = 0.95 * 256 / std::sqrt(384);
    require(std::abs(first[tone_bin] - std::log(amplitude)) < 1e-4, "incorrect Hann spectrum amplitude");
    require(std::abs(first[tone_bin - 1] - std::log(amplitude / 2)) < 1e-4, "incorrect Hann spectrum leakage");
    require(std::abs(features.energy[frame] - std::log(0.95 / std::sqrt(2))) < 1e-4, "incorrect log RMS");
    require(std::abs(features.energy[0] - std::log(0.95 / 2)) < 1e-4, "first window is not centered");
    require(std::abs(features.pitch[frame] - 375) < 1, "incorrect tone pitch");
}

template <typename Source>
void check_stream(const Source& source, const chibi::Features& features) {
    std::size_t frame = 0;
    chibi::for_each_frame(source, [&](const chibi::LogSpectrum& spectrum, float pitch, float energy) {
        require(pitch == features.pitch.at(frame) && energy == features.energy.at(frame), "wrong streaming features");
        require(std::equal(spectrum.begin(), spectrum.end(), features.logmag.begin() + frame * bins),
                "wrong streaming spectrum");
        ++frame;
    });
    require(frame == features.pitch.size(), "wrong streaming frame count");
}

void test_tone_and_wav() {
    const auto wave = tone(375, sample_rate + 13);
    const auto frames = (wave.size() + hop - 1) / hop;
    const auto features = chibi::analyze(wave);
    require(features.pitch.size() == frames && features.energy.size() == frames &&
                features.logmag.size() == frames * bins,
            "incorrect feature shape");
    check_tone(features);
    check_stream(wave, features);

    const TempDirectory directory;
    const auto path = directory.path / "tone.wav";
    write_wav(path, wave);
    const auto pcm = chibi::analyze(path.string());
    check_tone(pcm);
    check_stream(path.string(), pcm);
    write_wav(path, wave, sample_rate, 1, true);
    check_tone(chibi::analyze(path.string()));

    std::filesystem::resize_file(path, std::filesystem::file_size(path) - 1);
    check_wav_rejected(path);
    write_wav(path, wave, 16000);
    check_wav_rejected(path);
    write_wav(path, wave, sample_rate, 2);
    check_wav_rejected(path);
    write_wav(path, std::vector<float>(60 * sample_rate + 1));
    check_wav_rejected(path);
}

void test_voicing() {
    const auto silence = chibi::analyze(std::vector<float>(sample_rate));
    for (float pitch : silence.pitch) {
        require(pitch == 0, "silence was voiced");
    }
    for (float magnitude : silence.logmag) {
        require(std::abs(magnitude - std::log(1e-5f)) < 1e-6, "incorrect silence spectrum floor");
    }
    for (float energy : silence.energy) {
        require(std::abs(energy - std::log(1e-5f)) < 1e-6, "incorrect silence energy floor");
    }

    std::mt19937 generator(13);
    std::normal_distribution<float> normal(0.0f, 0.03f);
    std::vector<float> noise(sample_rate);
    for (auto& sample : noise) {
        sample = normal(generator);
    }
    const auto unvoiced = chibi::analyze(noise);
    for (float pitch : unvoiced.pitch) {
        require(pitch == 0, "white noise was voiced");
    }

    for (double hz : {50.0, 147.3, 1046.5, 1100.0}) {
        auto wave = tone(hz, sample_rate);
        for (int i = 0; i < sample_rate; ++i) {
            wave[i] += noise[i] + float(0.25 * std::sin(4 * pi * hz * i / sample_rate));
        }
        const auto voiced = chibi::analyze(wave);
        for (std::size_t frame = 2; frame + 3 < voiced.pitch.size(); ++frame) {
            require(std::abs(voiced.pitch[frame] - hz) < hz * 0.02, "inaccurate noisy tone pitch");
        }
    }
}

void test_invalid_samples() {
    for (const auto& wave : {std::vector<float>{}, {0, std::numeric_limits<float>::infinity()}}) {
        try {
            chibi::analyze(wave);
        } catch (const std::invalid_argument&) {
            continue;
        }
        throw std::runtime_error("invalid sample buffer was accepted");
    }
}

}  // namespace

int main() {
    try {
        test_tone_and_wav();
        test_voicing();
        test_invalid_samples();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
