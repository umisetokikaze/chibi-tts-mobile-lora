#include "train.h"
#include "audio_features.h"
#include "fit.h"
#include "prompts.h"
#include "vocoder.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <ostream>
#include <numeric>
#include <limits>
#include <stdexcept>

namespace chibi {
namespace {
constexpr int bands = 32;
using Spectrum = std::array<float, bands>;
struct Frame {
    int index;
    Spectrum shape;
    float level, pitch;
};
using Clip = std::vector<Frame>;

float median(Vec v) {
    if (v.empty()) throw std::runtime_error("no voiced frames");
    auto mid = v.begin() + v.size()/2;
    std::nth_element(v.begin(), mid, v.end());
    return *mid;
}

template <typename Audio>
Clip frames(const Audio& audio) {
    float peak = -std::numeric_limits<float>::infinity();
    Clip clip;
    int index = 0;
    // Reduce each spectrum immediately instead of retaining 513 bins per frame.
    for_each_frame(audio, [&](const LogSpectrum& logmag, float pitch, float energy) {
        Frame frame{index++, {}, energy, pitch};
        peak = std::max(peak, energy);
        if (energy - peak < -3.7f) return;
        for (int b = 0; b < bands; ++b) {
            double power = 0;
            for (int k = 0; k < 16; ++k)
                power += std::exp(2 * logmag[b*16 + k]);
            frame.shape[b] = .5 * std::log(power / 16 + 1e-9);
        }
        float avg = std::accumulate(frame.shape.begin(), frame.shape.end(), 0.f) / bands;
        for (auto& x : frame.shape) x -= avg;
        clip.push_back(frame);
    });
    for (auto& frame : clip) frame.level -= peak;
    clip.erase(std::remove_if(clip.begin(), clip.end(), [](const Frame& f) {
        return f.level < -3.7f;
    }), clip.end());
    return clip;
}

Spectrum mean(const Clip& c) {
    Spectrum s{};
    int n = 0;
    for (auto& f : c) {
        if (!f.pitch) continue;
        ++n;
        for (int b = 0; b < bands; ++b) s[b] += f.shape[b];
    }
    if (n < 16) throw std::runtime_error("need more clear voiced speech");
    for (auto& x : s) x /= n;
    return s;
}

// Match frames after removing the long-term spectral difference between speakers.
std::vector<int> align(const Clip& src, const Clip& dst, Spectrum a, Spectrum b) {
    int n = src.size(), m = dst.size();
    if (n > 2.5*m || m > 2.5*n) throw std::runtime_error("timing mismatch, read the paired prompt");
    std::vector<unsigned char> trace(n*m);
    Vec prev(m+1, 1e20f), row(m+1, 1e20f);
    prev[0] = 0;
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < m; ++j) {
            float cost = .3f * std::abs(src[i].level - dst[j].level)
                       + .6f * (bool(src[i].pitch) != bool(dst[j].pitch))
                       + 2.f * std::abs(float(i)/n - float(j)/m);
            for (int k = 0; k < 20; ++k)
                cost += .05f * std::abs(src[i].shape[k] - a[k] - dst[j].shape[k] + b[k]);
            float best = prev[j];
            int dir = 0;
            if (prev[j+1] + .2f < best) { best = prev[j+1] + .2f; dir = 1; }
            if (row[j] + .2f < best) { best = row[j] + .2f; dir = 2; }
            trace[i*m+j] = dir;
            row[j+1] = cost + best;
        }
        row.swap(prev);
        row[0] = 1e20f;
    }
    std::vector<int> match(n);
    for (int i = n-1, j = m-1; i >= 0 && j >= 0;) {
        match[i] = j;
        auto dir = trace[i*m+j];
        if (dir != 2) --i;
        if (dir != 1) --j;
    }
    return match;
}

// Both branches receive the same smooth log-magnitude correction. Leave gain,
// high quefrencies, subframe dynamics and anticausal coefficients untouched.
void cepstrum(const Spectrum& delta, Vec& y) {
    y.push_back(0);
    for (int k = 1; k < orders; ++k) {
        double sum = 0;
        for (int b = 0; b < bands; ++b)
            sum += delta[b] * std::cos(3.141592653589793 * k * (b + .5) / bands);
        y.push_back(2 * sum / bands * std::exp(-.002 * k*k));
    }
}

void append(Vec& x, const Vec& hidden, int frame) {
    auto first = hidden.begin() + frame * width;
    x.insert(x.end(), first, first + width);
}
} // namespace

Adapter train(const Weights& w, int voice, const std::vector<std::string>& paths, bool paired,
              std::ostream* diagnostics, const std::function<void(int, int)>& progress) {
    if (paths.empty() || paths.size() > 4 || (!paired && paths.size() != 1))
        throw std::invalid_argument("use a single free recording or 1 to 4 paired clips");
    const int count = paired ? int(paths.size()) : 4;
    int completed = 0;
    const auto tick = [&]() {
        if (progress) progress(++completed, int(paths.size()) + 2 * count + 1);
    };
    std::vector<Clip> reference;
    Vec pitch;
    for (const auto& path : paths) {
        auto clip = frames(path);
        if (paired && clip.size() > 800) throw std::runtime_error("paired prompt too long");
        mean(clip);
        for (auto& f : clip) if (f.pitch) pitch.push_back(f.pitch);
        reference.push_back(std::move(clip));
        tick();
    }
    if (pitch.size() < 45) throw std::runtime_error("record more voiced speech");
    float target = median(pitch);
    if (voice == -1) voice = target < 260 ? 0 : 1;
    if (diagnostics) *diagnostics << "base " << (voice ? "mio" : "yamato") << "\n";
    std::vector<States> cache;
    Vec x, baseline;
    for (int i = 0; i < count; ++i) {
        auto s = render(w, voice, i+1, false);
        for (int t = 0; t < int(s.prediction.size()) / 3; ++t) {
            if (s.prediction[t*3+1] <= 0 || s.prediction[t*3+2] < -1) continue;
            append(x, s.prosody, t);
            baseline.push_back(200 * std::exp(s.prediction[t*3]));
        }
        cache.push_back(std::move(s));
        tick();
    }
    float source = median(baseline);
    float shift = std::log(target / source);
    if (std::abs(shift) > 1.15f) throw std::runtime_error("pitch too far from base, try the other voice");
    auto p = fit(x, Vec(baseline.size(), shift), 1, 1, .03);
    if (diagnostics)
        *diagnostics << "F0 median Hz " << source << " -> " << target << ", log-shift RMSE "
                     << p.before << " -> " << p.after << '\n';
    x.clear();
    Vec y;
    for (int i = 0; i < count; ++i) {
        auto& s = cache[i];
        for (int t = 0; t < int(s.prediction.size()) / 3; ++t)
            s.prediction[t*3] += std::inner_product(p.down.begin(), p.down.end(),
                                                    s.prosody.begin() + t*width, 0.f);
        decode(w, s);
        auto src = frames(vocode(w, voice, s));
        auto& dst = reference[paired ? i : 0];
        auto a = mean(src), b = mean(dst);
        std::vector<int> match;
        if (paired) match = align(src, dst, a, b);
        for (size_t t = 0; t < src.size(); ++t) {
            if (!src[t].pitch) continue;
            Spectrum delta{};
            for (int k = 0; k < bands; ++k) {
                float d = b[k] - a[k];
                if (paired && dst[match[t]].pitch) {
                    float local = dst[match[t]].shape[k] - src[t].shape[k];
                    d += .55f * std::clamp(local - d, -1.5f, 1.5f);
                }
                delta[k] = .8f * std::clamp(d, -1.1f, 1.1f);
            }
            append(x, s.acoustic, src[t].index);
            cepstrum(delta, y);
        }
        tick();
    }
    auto h = fit(x, y, orders, rank, .15);
    if (diagnostics)
        *diagnostics << "voiced training frames " << x.size()/width << ", cepstral RMSE "
                     << h.before << " -> " << h.after << '\n';
    return {voice, p.down, h.down, h.up};
}
}
