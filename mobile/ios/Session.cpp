#include "Session.h"
#include "../prompts.h"
#include "../train.h"
#include "../vocoder.h"

#include <array>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <string_view>
#include <zlib.h>

namespace chibi {
namespace {
namespace fs = std::filesystem;

constexpr uint16_t zip_version = 20;
constexpr uint16_t zip_date = 0x21;  // January 1, 1980.

struct ZipFile {
    std::string_view name;
    uint32_t offset = 0;
    uint32_t crc = 0;
    uint32_t size = 0;
};

void write16(std::ostream& out, uint16_t value) {
    const uint8_t bytes[] = {uint8_t(value), uint8_t(value >> 8)};
    out.write(reinterpret_cast<const char*>(bytes), sizeof(bytes));
}

void write32(std::ostream& out, uint32_t value) {
    write16(out, uint16_t(value));
    write16(out, uint16_t(value >> 16));
}

uint32_t zip_offset(std::ostream& out) {
    const auto position = static_cast<std::streamoff>(out.tellp());
    if (position < 0 || position >= std::numeric_limits<uint32_t>::max())
        throw std::runtime_error("checkpoint exceeds ZIP size limit");
    return static_cast<uint32_t>(position);
}

void write_zip_metadata(std::ostream& out, const ZipFile& file) {
    write16(out, zip_version);
    write16(out, 0);  // Flags.
    write16(out, 0);  // Stored without compression.
    write16(out, 0);  // Time.
    write16(out, zip_date);
    write32(out, file.crc);
    write32(out, file.size);
    write32(out, file.size);
    write16(out, uint16_t(file.name.size()));
    write16(out, 0);  // Extra field length.
}

template<typename Emit>
void write_zip_file(std::ostream& out, ZipFile& file, Emit emit) {
    file.offset = zip_offset(out);
    write32(out, 0x04034b50);
    write_zip_metadata(out, file);
    out << file.name;
    const auto start = zip_offset(out);
    uLong crc = crc32(0, Z_NULL, 0);
    emit([&](std::string_view bytes) {
        if (bytes.size() > std::numeric_limits<uInt>::max()) throw std::runtime_error("ZIP chunk too large");
        crc = crc32(crc, reinterpret_cast<const Bytef*>(bytes.data()), static_cast<uInt>(bytes.size()));
        out.write(bytes.data(), bytes.size());
    });
    const auto end = zip_offset(out);
    file.crc = static_cast<uint32_t>(crc);
    file.size = end - start;
    out.seekp(file.offset + 4);  // Backfill the CRC and sizes in the local header.
    write_zip_metadata(out, file);
    out.seekp(end);
}

void archive_checkpoint(const fs::path& path, const std::string& base, const Weights& weights, int voice) {
    if (fs::exists(path)) throw std::runtime_error("output already exists: " + path.string());
    std::ifstream license(fs::path(base) / "LICENSE", std::ios::binary);
    if (!license || license.peek() == EOF) throw std::runtime_error("missing LICENSE");
    std::ofstream out;
    out.exceptions(std::ios::failbit | std::ios::badbit);
    out.open(path, std::ios::binary);
    std::array<ZipFile, 3> files{{{"model.safetensors"}, {"config.json"}, {"LICENSE"}}};
    write_zip_file(out, files[0], [&](auto write) { write_model(base, weights, write); });
    write_zip_file(out, files[1], [&](auto write) { write(personal_config(base, voice)); });
    write_zip_file(out, files[2], [&](auto write) {
        std::array<char, 8192> buffer;
        while (license.read(buffer.data(), buffer.size()) || license.gcount())
            write({buffer.data(), static_cast<size_t>(license.gcount())});
        if (license.bad() || !license.eof()) throw std::runtime_error("cannot read LICENSE");
    });

    const auto directory = zip_offset(out);
    for (const auto& file : files) {
        write32(out, 0x02014b50);
        write16(out, zip_version);
        write_zip_metadata(out, file);
        write16(out, 0);  // Entry comment length.
        write16(out, 0);  // Entry disk number.
        write16(out, 0);  // Internal attributes.
        write32(out, 0);  // External attributes.
        write32(out, file.offset);
        out << file.name;
    }
    const auto directory_size = zip_offset(out) - directory;
    write32(out, 0x06054b50);
    write16(out, 0);  // Disk number.
    write16(out, 0);  // Central directory disk number.
    write16(out, files.size());
    write16(out, files.size());
    write32(out, directory_size);
    write32(out, directory);
    write16(out, 0);  // Archive comment length.
    out.close();
}

void render_previews(Weights& weights, const Adapter& adapter, const fs::path& work, const Progress& progress) {
    auto states = render(weights, adapter.voice, 5);
    save_audio((work / "before.wav").string(), vocode(weights, adapter.voice, states));

    progress(3, 1, 2);
    apply_pitch(weights, adapter);
    apply_timbre(weights, adapter);
    refresh_pitch(weights, states);
    decode(weights, states);
    save_audio((work / "after.wav").string(), vocode(weights, adapter.voice, states));
}

}  // namespace

int run_session(const std::string& base, const std::string& work, int voice,
                const std::vector<std::string>& clips, bool paired, const Progress& progress) {
    if (voice < -1 || voice > 1) throw std::invalid_argument("invalid voice");
    const fs::path folder(work);
    progress(1, 0, 1);
    auto weights = load_base(base);
    progress(2, 0, 1);
    const auto adapter = train(weights, voice, clips, paired, nullptr, [&](int completed, int total) {
        progress(2, completed, total);
    });
    save_adapter((folder / "voice.safetensors").string(), adapter);
    progress(3, 0, 2);
    render_previews(weights, adapter, folder, progress);
    progress(4, 0, 1);
    archive_checkpoint(folder / "chibi-voice.zip", base, weights, adapter.voice);
    return adapter.voice;
}

}  // namespace chibi
