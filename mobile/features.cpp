#include "audio_features.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <stdexcept>

namespace chibi {
namespace {

constexpr int sample_rate = 24000;
constexpr int max_samples = 60 * sample_rate;
constexpr int window_size = 1024;
constexpr int hop_size = 256;
constexpr int bins = window_size / 2 + 1;
constexpr float log_floor = 1e-5f;
constexpr double target_peak = 0.95;
constexpr double pi = 3.14159265358979323846;

std::uint16_t little_u16(const unsigned char* bytes) {
    return std::uint16_t(bytes[0] | (std::uint16_t(bytes[1]) << 8));
}

std::uint32_t little_u32(const unsigned char* bytes) {
    return little_u16(bytes) | (std::uint32_t(little_u16(bytes + 2)) << 16);
}

struct PCM16 {
    std::vector<unsigned char> bytes;
    std::size_t size() const { return bytes.size() / 2; }
    float operator[](std::size_t index) const {
        const int value = little_u16(bytes.data() + 2 * index);
        return (value < 32768 ? value : value - 65536) / 32768.0f;
    }
};

PCM16 read_wav(const std::string& path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    if (!file) {
        throw std::runtime_error("cannot open WAV: " + path);
    }
    const std::streamoff file_size = file.tellg();
    file.seekg(0);
    std::array<unsigned char, 12> riff{};
    if (!file.read(reinterpret_cast<char*>(riff.data()), riff.size()) ||
        std::memcmp(riff.data(), "RIFF", 4) || std::memcmp(riff.data() + 8, "WAVE", 4)) {
        throw std::runtime_error("expected a RIFF/WAVE file: " + path);
    }
    const std::streamoff riff_end = 8 + std::streamoff(little_u32(riff.data() + 4));
    if (riff_end < std::streamoff(riff.size()) || riff_end > file_size) {
        throw std::runtime_error("invalid RIFF length: " + path);
    }

    bool has_format = false;
    std::streamoff data_offset = 0;
    std::uint32_t data_size = 0;
    for (std::streamoff offset = riff.size(); offset < riff_end;) {
        std::array<unsigned char, 8> chunk{};
        file.seekg(offset);
        if (riff_end - offset < std::streamoff(chunk.size()) ||
            !file.read(reinterpret_cast<char*>(chunk.data()), chunk.size())) {
            throw std::runtime_error("incomplete WAV chunk header: " + path);
        }
        offset += chunk.size();
        const std::uint32_t size = little_u32(chunk.data() + 4);
        const std::streamoff padded_size = std::streamoff(size) + (size & 1);
        if (padded_size > riff_end - offset) {
            throw std::runtime_error("WAV chunk exceeds RIFF length: " + path);
        }

        if (std::memcmp(chunk.data(), "fmt ", 4) == 0) {
            std::array<unsigned char, 40> format{};
            if (has_format || size < 16 ||
                !file.read(reinterpret_cast<char*>(format.data()), std::min<std::size_t>(size, format.size()))) {
                throw std::runtime_error("invalid WAV format chunk: " + path);
            }
            constexpr unsigned char pcm_guid[] = {
                1, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113
            };
            const std::uint16_t tag = little_u16(format.data());
            const std::uint32_t extension_size = little_u16(format.data() + 16);
            const bool extensible_pcm = tag == 0xfffe && extension_size >= 22 &&
                size >= 18 + extension_size && little_u16(format.data() + 18) == 16 &&
                std::memcmp(format.data() + 24, pcm_guid, sizeof(pcm_guid)) == 0;
            if ((tag != 1 && !extensible_pcm) || little_u16(format.data() + 2) != 1 ||
                little_u32(format.data() + 4) != sample_rate || little_u32(format.data() + 8) != 2 * sample_rate ||
                little_u16(format.data() + 12) != 2 || little_u16(format.data() + 14) != 16) {
                throw std::runtime_error("expected mono PCM16 WAV at 24000 Hz: " + path);
            }
            has_format = true;
        } else if (std::memcmp(chunk.data(), "data", 4) == 0) {
            if (data_offset || !size || size % 2 || size > 2 * max_samples) {
                throw std::runtime_error("expected one nonempty PCM data chunk of up to 60 seconds: " + path);
            }
            data_offset = offset;
            data_size = size;
        }
        offset += padded_size;
    }
    if (!has_format || !data_offset) {
        throw std::runtime_error("WAV is missing its format or data: " + path);
    }

    PCM16 pcm{std::vector<unsigned char>(data_size)};
    file.seekg(data_offset);
    if (!file.read(reinterpret_cast<char*>(pcm.bytes.data()), data_size)) {
        throw std::runtime_error("incomplete WAV audio: " + path);
    }
    return pcm;
}

using Complex = std::complex<float>;

void fft(std::array<Complex, window_size>& spectrum, const std::array<Complex, window_size / 2>& roots) {
    for (int i = 1, j = 0; i < window_size; ++i) {
        int bit = window_size / 2;
        while (j & bit) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            std::swap(spectrum[i], spectrum[j]);
        }
    }
    for (int width = 2; width <= window_size; width *= 2) {
        const int half = width / 2;
        for (int start = 0; start < window_size; start += width) {
            for (int i = 0; i < half; ++i) {
                const Complex even = spectrum[start + i];
                const Complex odd = roots[i * (window_size / width)] * spectrum[start + half + i];
                spectrum[start + i] = even + odd;
                spectrum[start + half + i] = even - odd;
            }
        }
    }
}

float estimate_pitch(const std::array<float, window_size>& frame, float rms) {
    if (rms < 1e-3f) {
        return 0;
    }
    constexpr int pitch_rate = sample_rate / 2;
    constexpr int min_lag = (pitch_rate + 1100 - 1) / 1100;
    constexpr int max_lag = pitch_rate / 50 + 2;  // Keep noisy minima near the 50 Hz boundary.
    constexpr int compared = window_size / 2 - max_lag - 1;
    std::array<float, window_size / 2> samples;
    for (std::size_t i = 0; i < samples.size(); ++i) {
        samples[i] = 0.5f * (frame[2 * i] + frame[2 * i + 1]);
    }

    // YIN's cumulative mean normalizes equal-length differences at every lag.
    float sum = 0;
    float left = 1;
    float middle = 1;
    for (int lag = 1; lag <= max_lag + 1; ++lag) {
        const int start = (window_size / 2 - compared - lag) / 2;
        float difference = 0;
        for (int i = start; i < start + compared; ++i) {
            const float delta = samples[i] - samples[i + lag];
            difference += delta * delta;
        }
        sum += difference;
        const float right = sum > 0 ? difference * lag / sum : 1;
        if (lag > min_lag && middle < 0.2f && middle < left && middle <= right) {
            const float offset = 0.5f * (left - right) / (left - 2 * middle + right);
            return std::clamp(pitch_rate / (lag - 1 + offset), 50.0f, 1100.0f);
        }
        left = middle;
        middle = right;
    }
    return 0;
}

template <typename Wave>
void extract(const Wave& wave, const FrameSink& sink) {
    if (!wave.size() || wave.size() > max_samples) {
        throw std::invalid_argument("expected nonempty audio of up to 60 seconds at 24000 Hz");
    }
    float peak = 0;
    for (std::size_t i = 0; i < wave.size(); ++i) {
        const float sample = wave[i];
        if (!std::isfinite(sample)) {
            throw std::invalid_argument("expected finite mono samples");
        }
        peak = std::max(peak, std::abs(sample));
    }
    const double gain = peak > log_floor ? target_peak / peak : 1.0;

    std::array<float, window_size> window;
    std::array<Complex, window_size / 2> roots;
    double window_energy = 0;
    for (int i = 0; i < window_size; ++i) {
        const double phase = 2 * pi * i / window_size;
        window[i] = float(0.5 * (1 - std::cos(phase)));
        window_energy += double(window[i]) * window[i];
        if (i < window_size / 2) {
            roots[i] = Complex(float(std::cos(phase)), float(-std::sin(phase)));
        }
    }
    const float spectral_scale = float(1 / std::sqrt(window_energy));

    const int frames = (int(wave.size()) + hop_size - 1) / hop_size;
    LogSpectrum logmag;
    static_assert(std::tuple_size_v<LogSpectrum> == bins);
    for (int t = 0; t < frames; ++t) {
        const int start = t * hop_size - window_size / 2;
        std::array<float, window_size> frame;
        std::array<Complex, window_size> spectrum;
        double squared_sum = 0;
        for (int i = 0; i < window_size; ++i) {
            const int index = start + i;
            const float sample = index >= 0 && index < int(wave.size()) ? float(wave[index] * gain) : 0;
            frame[i] = sample;
            squared_sum += double(sample) * sample;
            spectrum[i] = sample * window[i];
        }
        const float rms = float(std::sqrt(squared_sum / window_size));
        const float energy = std::log(std::max(rms, log_floor));
        const float pitch = estimate_pitch(frame, rms);
        fft(spectrum, roots);
        for (int bin = 0; bin < bins; ++bin) {
            logmag[bin] = std::log(std::max(std::abs(spectrum[bin]) * spectral_scale, log_floor));
        }
        sink(logmag, pitch, energy);
    }
}

template <typename Wave>
Features collect(const Wave& wave) {
    Features result;
    if (wave.size() <= max_samples) {
        const auto frames = (wave.size() + hop_size - 1) / hop_size;
        result.logmag.reserve(frames * bins);
        result.pitch.reserve(frames);
        result.energy.reserve(frames);
    }
    extract(wave, [&](const LogSpectrum& spectrum, float pitch, float energy) {
        result.logmag.insert(result.logmag.end(), spectrum.begin(), spectrum.end());
        result.pitch.push_back(pitch);
        result.energy.push_back(energy);
    });
    return result;
}

}  // namespace

void for_each_frame(const std::string& path, const FrameSink& sink) {
    extract(read_wav(path), sink);
}

void for_each_frame(const std::vector<float>& wave, const FrameSink& sink) {
    extract(wave, sink);
}

Features analyze(const std::string& path) {
    return collect(read_wav(path));
}

Features analyze(const std::vector<float>& wave) {
    return collect(wave);
}

}  // namespace chibi
