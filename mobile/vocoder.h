#pragma once

#include "forward.h"

namespace chibi {

// Synthesize the released 24 kHz checkpoint. Durations include the BOS and EOS frames.
Vec vocode(const Weights& w, int voice, const States& states);

}  // namespace chibi
