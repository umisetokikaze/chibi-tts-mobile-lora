#pragma once

#include <string>
#include <unordered_map>
#include <vector>

namespace chibi {

using Vec = std::vector<float>;
using Weights = std::unordered_map<std::string, Vec>;

struct States {
    Vec prosody;     // [frames, 192]
    Vec prediction;  // [frames, 3], with the inference vowel voicing rule
    Vec acoustic;    // [frames, 192], empty if the decoder was skipped
    std::vector<int> durations;
};

States forward(const Weights& w, int voice, const std::vector<int>& tokens,
               const std::vector<int>& stress, const std::vector<int>& durations = {}, bool run_decoder = true);
void refresh_pitch(const Weights& w, States& states);
void decode(const Weights& w, States& states);

}  // namespace chibi
