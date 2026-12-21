#pragma once
#include "forward.h"
#include <functional>
#include <string_view>

namespace chibi {
constexpr int width = 192, rank = 4, orders = 24;
struct Adapter {
    int voice;
    Vec pitch;   // 1 x width
    Vec down;    // rank x width
    Vec up;      // orders x rank, before undoing the lifter
};

Weights load_base(const std::string& folder);
void save_adapter(const std::string& path, const Adapter& adapter);
Adapter load_adapter(const std::string& path);
void apply_pitch(Weights& w, const Adapter& a);
void apply_timbre(Weights& w, const Adapter& a);
std::string personal_config(const std::string& base, int voice);
void write_model(const std::string& base, const Weights& weights,
                 const std::function<void(std::string_view)>& write);
void merge(const std::string& base, const std::string& output, const Weights& weights, int voice);
void save_audio(const std::string& path, const Vec& wave);
}
