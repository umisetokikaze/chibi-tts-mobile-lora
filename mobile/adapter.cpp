#include "adapter.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string_view>

namespace chibi {
namespace {
namespace fs = std::filesystem;
constexpr size_t header_bytes = 18624, model_bytes = 18150892;
static_assert(sizeof(float) == 4 && sizeof(uint64_t) == 8);

std::string read_exact(const std::string& path, size_t size) {
    std::ifstream input(path, std::ios::binary);
    std::string bytes(size, '\0');
    if (!input.read(bytes.data(), size) || input.peek() != EOF)
        throw std::runtime_error("missing or wrong size: " + path);
    return bytes;
}

// Fingerprint the pinned release, including its tensor layout. This detects version
// mistakes, not tampering. The download script verifies the publisher's SHA-256.
uint64_t fingerprint(std::string_view bytes, uint64_t hash = 14695981039346656037ULL) {
    for (unsigned char c : bytes) hash = (hash ^ c) * 1099511628211ULL;
    return hash;
}

void identity(std::string_view bytes, uint64_t expected) {
    if (fingerprint(bytes) != expected) throw std::runtime_error("expected the original chibi-tts-small v0.1.0 files");
}

std::string config(const std::string& base) {
    auto card = read_exact(base + "/config.json", 3201);
    identity(card, 0xd98801575bec3a71ULL);
    return card;
}

struct Tensor { std::string name; size_t count; };

std::vector<Tensor> layout(const std::string& header) {
    std::vector<Tensor> tensors;
    size_t pos = 9, offset = 0;
    while (pos < header_bytes && header.at(pos) == '"') {
        size_t end = header.find('"', pos + 1);
        auto key = header.substr(pos + 1, end - pos - 1);
        size_t start = header.find("\"data_offsets\":[", end);
        if (start == std::string::npos) throw std::runtime_error("missing offsets");
        size_t comma = header.find(',', start);
        auto lo = std::stoull(header.substr(start + 16));
        auto hi = std::stoull(header.substr(comma + 1));
        if (lo != offset || hi <= lo || hi > model_bytes - header_bytes || hi % 4)
            throw std::runtime_error("invalid base tensor");
        tensors.push_back({key, size_t(hi - lo) / 4});
        offset = hi;
        pos = header.find(']', comma) + 3;
    }
    if (tensors.size() != 184 || offset != model_bytes - header_bytes)
        throw std::runtime_error("incomplete base checkpoint");
    return tensors;
}

std::ofstream create(const std::string& path) {
    if (fs::exists(path)) throw std::runtime_error("output already exists: " + path);
    std::ofstream out;
    out.exceptions(std::ios::failbit | std::ios::badbit);
    out.open(path, std::ios::binary);
    return out;
}

std::string adapter_header(int voice) {
    std::ostringstream json;
    json << R"({"__metadata__":{"format":"chibi-speaker-lora-v1","scale":"1","base":"863f3fa6dce356eb328f31266a624e83976b74df57d5e5d703c78aba40eb9092","voice":")"
         << (voice ? "mio" : "yamato") << "\"}";
    size_t offset = 0;
    auto add = [&](const std::string& name, int rows, int cols) {
        json << ",\"" << name << "\":{\"dtype\":\"F32\",\"shape\":[" << rows << ',' << cols
             << "],\"data_offsets\":[" << offset << ',';
        offset += 4 * rows * cols;
        json << offset << "]}";
    };
    add("prosody_head.lora_A.weight", 1, width);
    add("prosody_head.lora_B.weight", 3, 1);
    for (auto name : {std::string("vocoder.harmonic"), std::string("vocoder.noise")}) {
        add(name + ".lora_A.weight", rank, width);
        add(name + ".lora_B.weight", name == "vocoder.noise" ? 36 : 98, rank);
    }
    json << "}";
    std::string header = json.str();
    // Reserve the same header space for both voice names.
    header.resize((header.size() + (voice ? 3 : 0) + 7) / 8 * 8, ' ');
    uint64_t size = header.size();
    return std::string(reinterpret_cast<const char*>(&size), 8) + header;
}

Vec factors(const Adapter& a) {
    Vec data = a.pitch;
    data.insert(data.end(), {1.f, 0.f, 0.f});
    for (int rows : {98, 36}) {
        data.insert(data.end(), a.down.begin(), a.down.end());
        for (int i = 0; i < rows; ++i)
            for (int j = 0; j < rank; ++j)
                data.push_back(i < orders ? a.up.at(i * rank + j) * (1 + i * .25f) : 0.f);
    }
    for (float f : data)
        if (!std::isfinite(f) || std::abs(f) > 10) throw std::runtime_error("invalid adapter coefficient");
    return data;
}
} // namespace

Weights load_base(const std::string& folder) {
    config(folder);
    std::ifstream file(folder + "/model.safetensors", std::ios::binary);
    std::string header(header_bytes, 0);
    if (!file.read(header.data(), header.size())) throw std::runtime_error("cannot read model.safetensors");
    identity(header, 0x5caa1c544771812aULL);
    uint64_t hash = fingerprint(header);
    Weights w;
    for (const auto& t : layout(header)) {
        auto& values = w[t.name];
        values.resize(t.count);
        auto data = reinterpret_cast<char*>(values.data());
        if (!file.read(data, t.count*4)) throw std::runtime_error("truncated tensor");
        hash = fingerprint({data, t.count*4}, hash);
    }
    if (hash != 0x347aabc498afce1fULL || file.peek() != EOF)
        throw std::runtime_error("unexpected model.safetensors contents");
    return w;
}

void save_adapter(const std::string& path, const Adapter& a) {
    auto data = factors(a);
    auto out = create(path);
    out << adapter_header(a.voice);
    out.write(reinterpret_cast<const char*>(data.data()), data.size() * 4);
    out.close();
}

Adapter load_adapter(const std::string& path) {
    Adapter a{0, Vec(width), Vec(rank * width), Vec(orders * rank)};
    auto size = factors(a).size() * 4;
    auto header = adapter_header(0);
    auto bytes = read_exact(path, header.size() + size);
    if (bytes.compare(0, header.size(), header)) {
        a.voice = 1;
        header = adapter_header(1);
        if (bytes.compare(0, header.size(), header)) throw std::runtime_error("unsupported adapter header");
    }
    Vec v(size / 4);
    std::memcpy(v.data(), bytes.data() + header.size(), size);
    std::copy_n(v.begin(), width, a.pitch.begin());
    auto first = v.begin() + width + 3;
    std::copy_n(first, a.down.size(), a.down.begin());
    auto b = first + a.down.size();
    for (size_t i = 0; i < a.up.size(); ++i) a.up[i] = b[i] / (1 + (i / rank) * .25f);
    if (v != factors(a)) throw std::runtime_error("invalid tied adapter");
    return a;
}

void apply_pitch(Weights& w, const Adapter& a) {
    auto& p = w.at("prosody_head.weight");
    for (int i = 0; i < width; ++i) p.at(i) += a.pitch.at(i);
}

void apply_timbre(Weights& w, const Adapter& a) {
    for (auto key : {"vocoder.harmonic.weight", "vocoder.noise.weight"}) {
        auto& matrix = w.at(key);
        for (int i = 0; i < orders; ++i)
            for (int j = 0; j < width; ++j) {
                float delta = 0;
                for (int k = 0; k < rank; ++k)
                    delta += (a.up.at(i * rank + k) * (1 + i * .25f)) * a.down.at(k * width + j);
                matrix.at(i * width + j) += delta;
            }
    }
}

std::string personal_config(const std::string& base, int voice) {
    auto card = config(base);
    card.insert(card.find("chibi-tts-small") + 15, "-personal");
    card.insert(card.find("\"data\": [") + 9,
                std::string("\n  {\"name\": \"Local speaker recording\", \"use\": \"Mobile LoRA on ") +
                (voice ? "mio" : "yamato") + "\", \"license\": \"unspecified\"},");
    return card;
}

void write_model(const std::string& base, const Weights& w,
                 const std::function<void(std::string_view)>& write) {
    std::string header(header_bytes, '\0');
    std::ifstream in(base + "/model.safetensors", std::ios::binary);
    if (!in.read(header.data(), header.size())) throw std::runtime_error("cannot read header");
    identity(header, 0x5caa1c544771812aULL);
    auto tensors = layout(header);
    write(header);
    for (const auto& t : tensors) {
        const auto& v = w.at(t.name);
        if (v.size() != t.count) throw std::runtime_error("unexpected tensor size");
        write({reinterpret_cast<const char*>(v.data()), v.size() * sizeof(float)});
    }
}

void merge(const std::string& base, const std::string& output, const Weights& w, int voice) {
    const auto card = personal_config(base, voice);
    if (!fs::create_directory(output)) throw std::runtime_error("choose a new checkpoint directory");
    auto file = create(output + "/model.safetensors");
    write_model(base, w, [&](std::string_view bytes) { file.write(bytes.data(), bytes.size()); });
    file.close();
    auto json = create(output + "/config.json");
    json << card;
    json.close();
}

void save_audio(const std::string& path, const Vec& wave) {
    float peak = 1;
    for (float x : wave) {
        if (!std::isfinite(x)) throw std::runtime_error("non-finite waveform");
        peak = std::max(peak, std::abs(x));
    }
    auto out = create(path);
    auto write = [&](uint32_t x, int n = 4) { out.write(reinterpret_cast<const char*>(&x), n); };
    out << "RIFF"; write(36 + wave.size() * 2); out << "WAVEfmt ";
    write(16); write(1, 2); write(1, 2); write(24000); write(48000); write(2, 2); write(16, 2);
    out << "data"; write(wave.size() * 2);
    for (float x : wave) write(int(std::round(x * 32440 / peak)), 2);
    out.close();
}
} // namespace chibi
