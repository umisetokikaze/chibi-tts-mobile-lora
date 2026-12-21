#pragma once
#include "adapter.h"
#include <iosfwd>

namespace chibi {
Adapter train(const Weights& w, int voice, const std::vector<std::string>& paths, bool paired,
              std::ostream* diagnostics = nullptr, const std::function<void(int, int)>& progress = {});
}
