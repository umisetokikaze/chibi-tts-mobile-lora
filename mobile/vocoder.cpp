#include "vocoder.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstdint>
#include <optional>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

namespace chibi {
namespace {

constexpr int sample_rate = 24000;
constexpr int frame_hop = 256;
constexpr int channels = 192;
constexpr int max_frames = 3000;
constexpr int harmonic_fft = 512;
constexpr int noise_fft = 256;
constexpr int harmonic_causal = 80;
constexpr int harmonic_anticausal = 16;
constexpr int noise_causal = 32;
constexpr double pi = 3.14159265358979323846;
constexpr float tau = static_cast<float>(2 * pi);
using Complex = std::complex<float>;

class NormalNoise {
public:
    explicit NormalNoise(std::uint32_t seed) : engine_(seed) {}

    float next() {
        if (has_spare_) {
            has_spare_ = false;
            return spare_;
        }
        // Box–Muller fixes the normal stream across standard library implementations.
        const double radius = std::sqrt(-2 * std::log(uniform()));
        const double angle = 2 * pi * uniform();
        spare_ = static_cast<float>(radius * std::sin(angle));
        has_spare_ = true;
        return static_cast<float>(radius * std::cos(angle));
    }

private:
    double uniform() { return (engine_() + 0.5) / 4294967296.0; }

    std::mt19937 engine_;
    float spare_ = 0;
    bool has_spare_ = false;
};

struct FourierPlan {
    explicit FourierPlan(int size)
        : size(size), hop(size / 4), reversed(size), roots(size / 2), window(size) {
        for (int i = 0; i < size; ++i) {
            reversed[i] = (reversed[i / 2] / 2) + (i % 2) * (size / 2);
            const double angle = 2 * pi * i / size;
            window[i] = static_cast<float>(0.5 - 0.5 * std::cos(angle));
            if (i < size / 2)
                roots[i] = Complex(static_cast<float>(std::cos(angle)), -static_cast<float>(std::sin(angle)));
        }
    }

    void transform(std::vector<Complex>& spectrum, bool inverse = false) const {
        for (int i = 0; i < size; ++i) {
            if (i < reversed[i])
                std::swap(spectrum[i], spectrum[reversed[i]]);
        }
        for (int length = 2; length <= size; length *= 2) {
            const int half = length / 2;
            const int stride = size / length;
            for (int begin = 0; begin < size; begin += length) {
                for (int i = 0; i < half; ++i) {
                    const Complex root = roots[i * stride];
                    const Complex even = spectrum[begin + i];
                    const Complex odd = spectrum[begin + i + half] * (inverse ? std::conj(root) : root);
                    spectrum[begin + i] = even + odd;
                    spectrum[begin + i + half] = even - odd;
                }
            }
        }
        if (inverse) {
            for (Complex& value : spectrum)
                value /= static_cast<float>(size);
        }
    }

    int size, hop;
    std::vector<int> reversed;
    std::vector<Complex> roots;
    Vec window;
};

class HarmonicPhase {
public:
    HarmonicPhase() {
        double squared_norm = 0;
        std::array<double, smooth_width> hann{};
        for (int i = 0; i < smooth_width; ++i) {
            hann[i] = 0.5 - 0.5 * std::cos(2 * pi * (i + 1) / (smooth_width + 2));
            squared_norm += hann[i] * hann[i];
            draw(i);
        }
        for (int i = 0; i < smooth_width; ++i)
            kernel_[i] = static_cast<float>(hann[i] / std::sqrt(squared_norm));
    }

    float at(int bin) const {
        float smoothed = 0;
        for (int i = 0; i < smooth_width; ++i)
            smoothed += kernel_[i] * white_[(start_ + i) % smooth_width][bin];
        const float hz = bin * (static_cast<float>(sample_rate) / harmonic_fft);
        return smoothed * 1.2f * std::clamp((hz - 500.0f) / 1500.0f, 0.0f, 1.0f);
    }

    void advance() {
        draw(start_);
        start_ = (start_ + 1) % smooth_width;
    }

private:
    static constexpr int smooth_width = 5;
    static constexpr int bins = harmonic_fft / 2 + 1;

    void draw(int row) {
        for (float& value : white_[row])
            value = engine_.next();
    }

    NormalNoise engine_{104729};
    std::array<std::array<float, bins>, smooth_width> white_{};
    std::array<float, smooth_width> kernel_{};
    int start_ = 0;
};

Vec pulse_train(const Vec& prediction, int frames) {
    constexpr int phase_steps = 1 << 24;
    Vec knots(frames);
    for (int frame = 0; frame < frames; ++frame) {
        const float pitch = prediction[frame * 3];
        if (!std::isfinite(pitch))
            throw std::invalid_argument("vocoder pitch must be finite");
        knots[frame] = std::log(std::clamp(200.0f * std::exp(pitch), 50.0f, 1100.0f));
    }
    Vec samples(frames * frame_hop);
    int start_steps = 0;
    for (int frame = 0; frame < frames; ++frame) {
        const float here = knots[frame];
        const float next = knots[std::min(frame + 1, frames - 1)];
        const float start = static_cast<float>(start_steps) / phase_steps;
        double sum = 0;
        for (int sample = 0; sample < frame_hop; ++sample) {
            const float ramp = static_cast<float>(sample) / frame_hop;
            const float hz = std::exp(here * (1 - ramp) + next * ramp);
            sum += hz / sample_rate;
            const float cycle = static_cast<float>(sum) + start;
            const float theta = tau * (cycle - std::floor(cycle));
            const float harmonics = std::max(1.0f, (0.47f * sample_rate) / hz);
            const float whole = std::floor(harmonics);
            const float denominator = 2 * std::sin(theta * 0.5f);
            const float core = std::abs(denominator) < 1e-6f ? whole
                : std::sin((whole + 0.5f) * theta) / denominator - 0.5f;
            const float wave = core + (harmonics - whole) * std::cos((whole + 1) * theta);
            samples[frame * frame_hop + sample] = wave * std::sqrt(2.0f / harmonics);
        }
        const float within = static_cast<float>(sum);
        const int steps = static_cast<int>(std::nearbyint((within - std::floor(within)) * phase_steps));
        start_steps = (start_steps + steps) % phase_steps;
    }
    return samples;
}

Vec project(const Weights& w, const std::string& name, const Vec& hidden, int frames, int width) {
    const auto& weight = w.at(name + ".weight");
    const auto& bias = w.at(name + ".bias");
    if (weight.size() != static_cast<std::size_t>(width * channels) || bias.size() != static_cast<std::size_t>(width))
        throw std::invalid_argument("invalid " + name + " shape");
    Vec projected(frames * width);
    for (int frame = 0; frame < frames; ++frame) {
        for (int row = 0; row < width; ++row) {
            float total = 0;
            for (int column = 0; column < channels; ++column)
                total += hidden[frame * channels + column] * weight[row * channels + column];
            projected[frame * width + row] = total + bias[row];
        }
    }
    return projected;
}

float lift(int quefrency) {
    return quefrency == 0 ? 2.0f : 1.0f / (1.0f + quefrency / 4.0f);
}

void overlap_add(Vec& output, const FourierPlan& fft, const Vec& source, const Vec& head,
                 int frames, int causal, int anticausal, HarmonicPhase* phase = nullptr) {
    const int size = static_cast<int>(source.size());
    const int steps = frame_hop / fft.hop;
    const int split = causal + anticausal;
    const int width = split + steps;
    std::vector<Complex> signal(fft.size), response(fft.size);
    Vec norm(size), branch(size);

    // The centered STFT also processes the zero-padded half window beyond the source.
    for (int subframe = 0; subframe <= frames * steps + 1; ++subframe) {
        const int sub = std::min(subframe, frames * steps - 1);
        const float* current = head.data() + (sub / steps) * width;
        const float* following = head.data() + (std::min(sub + 1, frames * steps - 1) / steps) * width;
        std::fill(response.begin(), response.end(), Complex{});
        for (int i = 0; i < causal; ++i) {
            const float cepstrum = anticausal ? 0.5f * (current[i] + following[i]) : current[i];
            response[i] = cepstrum * lift(i);
        }
        for (int i = 0; i < anticausal; ++i)
            response[fft.size - 1 - i] = 0.5f * (current[causal + i] + following[causal + i]) * lift(i + 1);
        response[0] += current[split + sub % steps];
        fft.transform(response);

        const int offset = subframe * fft.hop - fft.size / 2;
        const int start = std::max(0, -offset);
        const int end = std::min(fft.size, size - offset);
        std::fill(signal.begin(), signal.end(), Complex{});
        for (int i = start; i < end; ++i)
            signal[i] = source[offset + i] * fft.window[i];
        fft.transform(signal);
        for (int bin = 0; bin <= fft.size / 2; ++bin) {
            const float amplitude = std::exp(std::clamp(response[bin].real(), -14.0f, 6.0f));
            Complex filter = std::polar(amplitude, response[bin].imag());
            if (phase)
                filter *= std::polar(1.0f, phase->at(bin));
            signal[bin] *= filter;
        }
        if (phase)
            phase->advance();
        signal[0] = signal[0].real();
        signal[fft.size / 2] = signal[fft.size / 2].real();
        for (int bin = 1; bin < fft.size / 2; ++bin)
            signal[fft.size - bin] = std::conj(signal[bin]);
        fft.transform(signal, true);
        for (int i = start; i < end; ++i) {
            const float window = fft.window[i];
            branch[offset + i] += signal[i].real() * window;
            norm[offset + i] += window * window;
        }
    }
    for (int i = 0; i < size; ++i)
        output[i] += branch[i] / norm[i];
}

float edge_ramp(float x) {
    return 0.5f - 0.5f * std::cos(static_cast<float>(pi) * std::clamp(x, 0.0f, 1.0f));
}

}  // namespace

Vec vocode(const Weights& w, int voice, const States& states) {
    if (voice < 0 || voice > 1)
        throw std::invalid_argument("vocoder voice must identify yamato or mio");
    int frames = 0;
    for (int duration : states.durations) {
        if (duration < 0 || duration > max_frames - frames)
            throw std::invalid_argument("invalid vocoder duration");
        frames += duration;
    }
    if (frames == 0 || states.prediction.size() != static_cast<std::size_t>(frames * 3)
        || states.acoustic.size() != static_cast<std::size_t>(frames * channels))
        throw std::invalid_argument("vocoder states do not match durations");

    static const FourierPlan harmonic_plan(harmonic_fft), noise_plan(noise_fft);
    Vec wave(frames * frame_hop);
    std::optional<HarmonicPhase> phase;
    if (voice == 0)
        phase.emplace();
    overlap_add(wave, harmonic_plan, pulse_train(states.prediction, frames),
                project(w, "vocoder.harmonic", states.acoustic, frames,
                        harmonic_causal + harmonic_anticausal + frame_hop / harmonic_plan.hop),
                frames, harmonic_causal, harmonic_anticausal, phase ? &*phase : nullptr);

    NormalNoise engine(0);
    Vec noise(wave.size());
    for (float& sample : noise)
        sample = engine.next();
    overlap_add(wave, noise_plan, noise,
                project(w, "vocoder.noise", states.acoustic, frames, noise_causal + frame_hop / noise_plan.hop),
                frames, noise_causal, 0);

    const int lead = states.durations.front() * (frame_hop / 4);
    const int trail = states.durations.back() * (frame_hop / 4);
    const int size = static_cast<int>(wave.size());
    for (int i = 0; i < size; ++i) {
        const float up = lead ? edge_ramp(static_cast<float>(i - lead) / lead) : 1.0f;
        const float down = trail ? edge_ramp(static_cast<float>(size - trail - i) / trail) : 1.0f;
        wave[i] *= up * down;
        if (!std::isfinite(wave[i]))
            throw std::runtime_error("vocoder produced non-finite audio");
    }
    return wave;
}

}  // namespace chibi
