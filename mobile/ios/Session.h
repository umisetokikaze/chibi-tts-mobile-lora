#pragma once

#include <functional>
#include <string>
#include <vector>

namespace chibi {

using Progress = std::function<void(int stage, int completed, int total)>;

// Base contains the original checkpoint and LICENSE. Clips are canonical PCM WAV files.
// Progress stages: 1 loading, 2 training, 3 previews, 4 merged checkpoint and archive.
// Voice -1 selects automatically. Returns the selected voice index.
int run_session(const std::string& base, const std::string& work, int voice,
                const std::vector<std::string>& clips, bool paired, const Progress& progress);

}  // namespace chibi
