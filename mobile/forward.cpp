#include "forward.h"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>

#ifdef CHIBI_USE_BLAS
#ifdef __APPLE__
#include <Accelerate/Accelerate.h>
#else
#include <cblas.h>
#endif
#endif

namespace chibi {
namespace {

// Topology and text IDs of chibi-tts-small v0.1.0.
constexpr int channels = 192;
constexpr int heads = 4;
constexpr int head_width = channels / heads;
constexpr int expansion = 640;
constexpr int predictor_channels = 128;
constexpr int kernel = 7;
constexpr int max_tokens = 512;
constexpr int max_frames = 800;
constexpr int token_count = 53;
constexpr int pitch_values = 4;
constexpr int voice_count = 2;
constexpr int bos = 1;
constexpr int eos = 2;
constexpr int unknown_phone = 4;
constexpr int first_phone = 8;
constexpr int last_voiced_vowel = 12;

const float* tensor(const Weights& weights, const std::string& name, size_t size) {
    const auto it = weights.find(name);
    if (it == weights.end() || it->second.size() != size) {
        throw std::invalid_argument("missing or wrong-sized weight: " + name);
    }
    return it->second.data();
}

Vec affine(const Vec& x, int rows, int in, int out, const float* weight, const float* bias) {
    Vec y(rows * out);
#ifdef CHIBI_USE_BLAS
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, rows, out, in, 1.0f,
                x.data(), in, weight, in, 0.0f, y.data(), out);
    for (int i = 0; i < rows; ++i)
        for (int j = 0; j < out; ++j) y[i * out + j] += bias[j];
#else
    constexpr int width = 16;
    constexpr int tile_rows = 4;
    Vec packed(in * width);
    for (int col = 0; col < out; col += width) {
        const int active = std::min(width, out - col);
        std::fill(packed.begin(), packed.end(), 0.0f);
        for (int k = 0; k < in; ++k) {
            for (int j = 0; j < active; ++j) {
                packed[k * width + j] = weight[(col + j) * in + k];
            }
        }
        // Reuse each packed weight across four input rows. Output lanes can vectorize without reassociation.
        for (int row = 0; row < rows; row += tile_rows) {
            const int active_rows = std::min(tile_rows, rows - row);
            const float* input[tile_rows];
            for (int i = 0; i < tile_rows; ++i) {
                input[i] = x.data() + (row + std::min(i, active_rows - 1)) * in;
            }
            float sum[tile_rows][width] = {};
            for (int k = 0; k < in; ++k) {
                const float* column = packed.data() + k * width;
                for (int j = 0; j < width; ++j) {
                    sum[0][j] += input[0][k] * column[j];
                    sum[1][j] += input[1][k] * column[j];
                    sum[2][j] += input[2][k] * column[j];
                    sum[3][j] += input[3][k] * column[j];
                }
            }
            for (int i = 0; i < active_rows; ++i) {
                for (int j = 0; j < active; ++j) {
                    y[(row + i) * out + col + j] = sum[i][j] + bias[col + j];
                }
            }
        }
    }
#endif
    return y;
}

Vec linear(const Weights& w, const std::string& name, const Vec& x, int rows, int in, int out) {
    return affine(x, rows, in, out, tensor(w, name + ".weight", in * out), tensor(w, name + ".bias", out));
}

Vec normal(const Weights& w, const std::string& name, const Vec& x, int rows, int width) {
    const float* scale = tensor(w, name + ".weight", width);
    const float* bias = tensor(w, name + ".bias", width);
    Vec y(x.size());
    for (int i = 0; i < rows; ++i) {
        const float* src = x.data() + i * width;
        float* dst = y.data() + i * width;
        float mean = 0.0f;
        for (int j = 0; j < width; ++j) {
            mean += src[j];
        }
        mean /= width;
        float variance = 0.0f;
        for (int j = 0; j < width; ++j) {
            const float diff = src[j] - mean;
            variance += diff * diff;
        }
        const float inverse = 1.0f / std::sqrt(variance / width + 1e-5f);
        for (int j = 0; j < width; ++j) {
            dst[j] = (src[j] - mean) * inverse * scale[j] + bias[j];
        }
    }
    return y;
}

void gelu(Vec& x) {
    constexpr float inverse_sqrt_two = 0.7071067811865475f;
    for (float& value : x) {
        value = (0.5f * value) * (1.0f + std::erf(value * inverse_sqrt_two));
    }
}

void add(Vec& x, const Vec& y) {
    for (size_t i = 0; i < x.size(); ++i) {
        x[i] += y[i];
    }
}

struct Rotary {
    Vec cos;
    Vec sin;
};

Rotary rotary(int rows) {
    constexpr int pairs = head_width / 2;
    Rotary table{Vec(rows * pairs), Vec(rows * pairs)};
    for (int j = 0; j < pairs; ++j) {
        const float inverse = 1.0f / std::pow(10000.0f, static_cast<float>(j) / pairs);
        for (int i = 0; i < rows; ++i) {
            const float angle = i * inverse;
            table.cos[i * pairs + j] = std::cos(angle);
            table.sin[i * pairs + j] = std::sin(angle);
        }
    }
    return table;
}

void rotate(float* x, const Rotary& table, int row) {
    constexpr int pairs = head_width / 2;
    for (int j = 0; j < pairs; ++j) {
        const float a = x[2 * j];
        const float b = x[2 * j + 1];
        const float cos = table.cos[row * pairs + j];
        const float sin = table.sin[row * pairs + j];
        x[2 * j] = a * cos - b * sin;
        x[2 * j + 1] = a * sin + b * cos;
    }
}

#ifndef CHIBI_USE_BLAS
float dot_head(const float* a, const float* b) {
    float sums[4] = {};
    for (int i = 0; i < head_width; i += 4) {
        for (int j = 0; j < 4; ++j) {
            sums[j] += a[i + j] * b[i + j];
        }
    }
    return (sums[0] + sums[1]) + (sums[2] + sums[3]);
}

#endif

void softmax(float* scores, int rows) {
    const float max_score = *std::max_element(scores, scores + rows);
    float total = 0.0f;
    for (int j = 0; j < rows; ++j) {
        scores[j] = std::exp(scores[j] - max_score);
        total += scores[j];
    }
    const float inverse = 1.0f / total;
    for (int j = 0; j < rows; ++j) scores[j] *= inverse;
}

Vec attention(const Weights& w, const std::string& name, const Vec& x, int rows, const Rotary& table) {
    const float scale = 1.0f / std::sqrt(static_cast<float>(head_width));
    Vec qkv = linear(w, name + ".qkv", x, rows, channels, 3 * channels);
    Vec attended(rows * channels);
    Vec keys(rows * head_width);
    Vec values(rows * head_width);
#ifdef CHIBI_USE_BLAS
    // Bound the scratch space independently of the number of attention heads.
    constexpr int tile = 32;
    Vec scores(tile * rows);
#else
    Vec scores(rows);
#endif
    for (int head = 0; head < heads; ++head) {
        for (int i = 0; i < rows; ++i) {
            float* q = qkv.data() + i * 3 * channels + head * head_width;
            const float* k = q + channels;
            const float* v = k + channels;
            rotate(q, table, i);
            std::copy_n(k, head_width, keys.data() + i * head_width);
            rotate(keys.data() + i * head_width, table, i);
            std::copy_n(v, head_width, values.data() + i * head_width);
        }
#ifdef CHIBI_USE_BLAS
        for (int i = 0; i < rows; i += tile) {
            const int n = std::min(tile, rows - i);
            const float* query = qkv.data() + i * 3 * channels + head * head_width;
            float* dst = attended.data() + i * channels + head * head_width;
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, rows, head_width, scale,
                        query, 3 * channels, keys.data(), head_width, 0.0f, scores.data(), rows);
            for (int j = 0; j < n; ++j) softmax(scores.data() + j * rows, rows);
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, n, head_width, rows, 1.0f,
                        scores.data(), rows, values.data(), head_width, 0.0f, dst, channels);
        }
#else
        for (int i = 0; i < rows; ++i) {
            const float* query = qkv.data() + i * 3 * channels + head * head_width;
            float* dst = attended.data() + i * channels + head * head_width;
            for (int j = 0; j < rows; ++j) {
                scores[j] = dot_head(query, keys.data() + j * head_width) * scale;
            }
            softmax(scores.data(), rows);
            for (int j = 0; j < rows; ++j) {
                const float probability = scores[j];
                const float* value = values.data() + j * head_width;
                for (int k = 0; k < head_width; ++k) {
                    dst[k] += probability * value[k];
                }
            }
        }
#endif
    }
    return linear(w, name + ".out", attended, rows, channels, channels);
}

Vec depthwise(const Weights& w, const std::string& name, const Vec& x, int rows) {
    const float* weight = tensor(w, name + ".weight", channels * kernel);
    const float* bias = tensor(w, name + ".bias", channels);
    Vec transposed(channels * kernel);
    for (int j = 0; j < kernel; ++j) {
        for (int c = 0; c < channels; ++c) {
            transposed[j * channels + c] = weight[c * kernel + j];
        }
    }
    Vec y(x.size());
    for (int i = 0; i < rows; ++i) {
        float* dst = y.data() + i * channels;
        const int first = std::max(0, kernel / 2 - i);
        const int last = std::min(kernel, rows + kernel / 2 - i);
        for (int j = first; j < last; ++j) {
            const float* src = x.data() + (i + j - kernel / 2) * channels;
            for (int c = 0; c < channels; ++c) {
                dst[c] += src[c] * transposed[j * channels + c];
            }
        }
        for (int c = 0; c < channels; ++c) {
            dst[c] += bias[c];
        }
    }
    return y;
}

Vec stack(const Weights& w, const std::string& name, Vec x, int rows, int layers) {
    const Rotary table = rotary(rows);
    for (int layer = 0; layer < layers; ++layer) {
        const std::string block = name + ".blocks." + std::to_string(layer);
        Vec y = normal(w, block + ".norm1", x, rows, channels);
        add(x, attention(w, block + ".attention", y, rows, table));
        y = normal(w, block + ".norm2", x, rows, channels);
        y = depthwise(w, block + ".depthwise", y, rows);
        y = linear(w, block + ".expand", y, rows, channels, expansion);
        gelu(y);
        add(x, linear(w, block + ".project", y, rows, expansion, channels));
    }
    return normal(w, name + ".norm", x, rows, channels);
}

Vec conv3(const Weights& w, const std::string& name, const Vec& x, int rows, int in) {
    Vec windows(rows * in * 3);
    for (int i = 0; i < rows; ++i) {
        const int first = std::max(0, 1 - i);
        const int last = std::min(3, rows + 1 - i);
        for (int k = first; k < last; ++k) {
            const float* src = x.data() + (i + k - 1) * in;
            for (int j = 0; j < in; ++j) {
                windows[(i * in + j) * 3 + k] = src[j];
            }
        }
    }
    return linear(w, name, windows, rows, in * 3, predictor_channels);
}

std::vector<int> predict_durations(const Weights& w, const Vec& x, const std::vector<int>& tokens) {
    const int rows = static_cast<int>(tokens.size());
    Vec y = conv3(w, "duration.conv1", x, rows, channels);
    gelu(y);
    y = normal(w, "duration.norm1", y, rows, predictor_channels);
    y = conv3(w, "duration.conv2", y, rows, predictor_channels);
    gelu(y);
    y = normal(w, "duration.norm2", y, rows, predictor_channels);
    y = linear(w, "duration.out", y, rows, predictor_channels, 2);
    const float limit = std::log1p(400.0f);
    std::vector<int> durations(rows);
    for (int i = 0; i < rows; ++i) {
        const int token = tokens[i];
        if (!std::isfinite(y[2 * i]) || !std::isfinite(y[2 * i + 1])) {
            throw std::runtime_error("duration predictor produced non-finite values");
        }
        if (token == bos || token == eos || token == unknown_phone || token >= first_phone || y[2 * i + 1] > 0.0f) {
            const float frames = std::expm1(std::clamp(y[2 * i], 0.0f, limit));
            const int floor = static_cast<int>(frames);
            const float fraction = frames - floor;
            durations[i] = std::max(1, floor + (fraction > 0.5f || (fraction == 0.5f && floor % 2)));
        }
    }
    return durations;
}

int count_frames(const std::vector<int>& durations) {
    int frames = 0;
    for (int duration : durations) {
        if (duration < 0) {
            throw std::invalid_argument("duration cannot be negative");
        }
        if (duration > max_frames - frames) {
            throw std::invalid_argument("utterance exceeds 800 frames; split the input");
        }
        frames += duration;
    }
    if (frames == 0) {
        throw std::invalid_argument("utterance has no frames");
    }
    return frames;
}

int prosody_frames(const States& states) {
    if (states.prediction.empty() || states.prediction.size() % 3 != 0 || states.prediction.size() > max_frames * 3
        || states.prosody.size() != states.prediction.size() / 3 * channels) {
        throw std::invalid_argument("invalid prosody states");
    }
    return static_cast<int>(states.prediction.size() / 3);
}

}  // namespace

States forward(const Weights& w, int voice, const std::vector<int>& tokens,
               const std::vector<int>& stress, const std::vector<int>& durations, bool run_decoder) {
    if (tokens.empty() || tokens.size() > max_tokens || stress.size() != tokens.size()) {
        throw std::invalid_argument("invalid token or stress length");
    }
    if (voice < 0 || voice >= voice_count) {
        throw std::invalid_argument("invalid base voice");
    }
    if (!durations.empty() && durations.size() != tokens.size()) {
        throw std::invalid_argument("durations must give frames for every token");
    }
    States states;
    states.durations = durations;
    int frames = durations.empty() ? 0 : count_frames(durations);
    const int rows = static_cast<int>(tokens.size());
    const float* token_weights = tensor(w, "tokens.weight", token_count * channels);
    const float* stress_weights = tensor(w, "stress.weight", pitch_values * channels);
    const float* voice_weights = tensor(w, "voices.weight", voice_count * channels);
    Vec x(rows * channels);
    for (int i = 0; i < rows; ++i) {
        if (tokens[i] < 0 || tokens[i] >= token_count || stress[i] < 0 || stress[i] >= pitch_values) {
            throw std::invalid_argument("invalid token or stress ID");
        }
        for (int c = 0; c < channels; ++c) {
            x[i * channels + c] = token_weights[tokens[i] * channels + c] + stress_weights[stress[i] * channels + c]
                                 + voice_weights[voice * channels + c];
        }
    }
    x = stack(w, "encoder", std::move(x), rows, 4);
    if (durations.empty()) {
        states.durations = predict_durations(w, x, tokens);
        frames = count_frames(states.durations);
    }

    Vec positions(frames * 3);
    std::vector<int> owners(frames);
    int frame = 0;
    for (int i = 0; i < rows; ++i) {
        const int duration = states.durations[i];
        const float size = std::log1p(static_cast<float>(duration)) / 4.0f;
        for (int offset = 0; offset < duration; ++offset, ++frame) {
            const float relative = (offset + 0.5f) / duration;
            positions[3 * frame] = relative;
            positions[3 * frame + 1] = 1.0f - relative;
            positions[3 * frame + 2] = size;
            owners[frame] = i;
        }
    }
    Vec expanded = linear(w, "frame_position", positions, frames, 3, channels);
    const float* frame_voices = tensor(w, "frame_voices.weight", voice_count * channels);
    for (int i = 0; i < frames; ++i) {
        for (int c = 0; c < channels; ++c) {
            const int j = i * channels + c;
            expanded[j] = x[owners[i] * channels + c] + expanded[j] + frame_voices[voice * channels + c];
        }
    }
    states.prosody = stack(w, "prosody_stack", std::move(expanded), frames, 2);
    states.prediction = linear(w, "prosody_head", states.prosody, frames, channels, 3);
    for (int i = 0; i < frames; ++i) {
        const int token = tokens[owners[i]];
        if (token >= first_phone && token <= last_voiced_vowel) {
            states.prediction[3 * i + 1] = std::max(states.prediction[3 * i + 1], 2.0f);
        }
    }
    if (run_decoder) {
        decode(w, states);
    }
    return states;
}

void refresh_pitch(const Weights& w, States& states) {
    const int frames = prosody_frames(states);
    const auto prediction = linear(w, "prosody_head", states.prosody, frames, channels, 3);
    // Keep the voicing rule already applied in forward.
    for (int i = 0; i < frames; ++i) states.prediction[3 * i] = prediction[3 * i];
}

void decode(const Weights& w, States& states) {
    const int frames = prosody_frames(states);
    Vec condition(frames * 3);
    for (int i = 0; i < frames; ++i) {
        condition[3 * i] = std::clamp(states.prediction[3 * i], -2.0f, 1.8f);
        condition[3 * i + 1] = states.prediction[3 * i + 1] > 0.0f ? 1.0f : 0.0f;
        condition[3 * i + 2] = std::clamp(states.prediction[3 * i + 2], -4.5f, 3.0f);
    }
    Vec conditioned = linear(w, "prosody_projection", condition, frames, 3, channels);
    add(conditioned, states.prosody);
    states.acoustic = stack(w, "acoustic_stack", std::move(conditioned), frames, 5);
}

}  // namespace chibi
