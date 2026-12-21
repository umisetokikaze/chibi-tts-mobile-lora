#pragma once

#include <array>
#include <functional>
#include <string>
#include <vector>

namespace chibi {

struct Features {
    std::vector<float> logmag;  // Frames by 513 frequency bins, row-major.
    std::vector<float> pitch;   // Hz, 0 for unvoiced frames.
    std::vector<float> energy;  // Natural log of the frame RMS.
};

using LogSpectrum = std::array<float, 513>;
using FrameSink = std::function<void(const LogSpectrum&, float pitch, float energy)>;

// Frames are centered every 256 samples at 24 kHz, with zero padding at the edges.
// The file overload takes mono PCM16 WAV. Both accept up to 60 seconds.
void for_each_frame(const std::string& path, const FrameSink& sink);
void for_each_frame(const std::vector<float>& wave, const FrameSink& sink);
Features analyze(const std::string& path);
Features analyze(const std::vector<float>& wave);

}  // namespace chibi
