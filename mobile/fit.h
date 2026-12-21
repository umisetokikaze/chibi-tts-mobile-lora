#pragma once
#include "adapter.h"

namespace chibi {
// X is [frames, width], Y is [frames, outputs]. Returns A and B with Y ~ X A' B'.
struct Fit { Vec down, up; double before, after; };
Fit fit(const Vec& x, const Vec& y, int outputs, int components, double penalty);
}
