#include "../../adapter.h"
#include "../../prompts.h"
#include "../../vocoder.h"

#include <cstdio>
#include <exception>
#include <string>

int main(int argc, char** argv) {
    if (argc != 3) return 2;
    try {
        const auto weights = chibi::load_base(argv[1]);
        const std::string prefix = std::string(argv[2]) + "/mio-";
        constexpr int mio = 1;
        chibi::Vec joined;
        // Leave prompt 5 for the held-out before/after preview.
        for (int id = 1; id <= 4; ++id) {
            auto clip = chibi::vocode(weights, mio, chibi::render(weights, mio, id));
            chibi::save_audio(prefix + std::to_string(id) + ".wav", clip);
            joined.insert(joined.end(), clip.begin(), clip.end());
        }
        chibi::save_audio(prefix + "free.wav", joined);
    } catch (const std::exception& e) {
        std::fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}
