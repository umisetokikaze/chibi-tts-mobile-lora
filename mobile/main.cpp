#include "prompts.h"
#include "train.h"
#include "vocoder.h"
#include <chrono>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <sys/resource.h>

#ifdef CHIBI_STATIC
// Bionic requires at least 64-byte TLS alignment even in a static ARM64 executable.
alignas(64) thread_local char bionic_alignment;
#endif

namespace {
int voice_id(const std::string& name) {
    if (name == "yamato") return 0;
    if (name == "mio") return 1;
    throw std::invalid_argument("choose yamato or mio");
}

void run(int argc, char** argv) {
    using namespace chibi;
    std::string cmd = argc > 1 ? argv[1] : "";
    if (cmd == "prompts" && argc == 2) {
        int id = 1;
        for (auto& prompt : prompts) std::cout << id++ << " " << prompt.text << '\n';
        return;
    }
    if ((cmd == "train" || cmd == "paired") && argc >= 6) {
        int voice = std::string(argv[3]) == "auto" ? -1 : voice_id(argv[3]);
        auto w = load_base(argv[2]);
        auto a = train(w, voice, std::vector<std::string>(argv+5, argv+argc), cmd == "paired", &std::cout);
        save_adapter(argv[4], a);
        return;
    }
    if ((cmd == "preview" && argc == 6) || (cmd == "merge" && argc == 5)) {
        auto w = load_base(argv[2]);
        std::string selector = argv[3];
        int voice;
        if (cmd == "preview" && (selector == "yamato" || selector == "mio")) {
            voice = voice_id(selector);
        } else {
            auto a = load_adapter(selector);
            voice = a.voice;
            apply_pitch(w, a);
            apply_timbre(w, a);
        }
        if (cmd == "merge") {
            merge(argv[2], argv[4], w, voice);
            std::cout << "Use voice " << (voice ? "mio" : "yamato") << " in the merged checkpoint\n";
        } else {
            std::string id = argv[4];
            if (id.size() != 1) throw std::invalid_argument("expected a prompt number");
            save_audio(argv[5], vocode(w, voice, render(w, voice, id[0]-'0')));
        }
        return;
    }
    throw std::invalid_argument(
        "chibi-lora prompts\n"
        "chibi-lora train BASE auto|yamato|mio OUT.safetensors SPEECH.wav\n"
        "chibi-lora paired BASE auto|yamato|mio OUT.safetensors 1.wav [2.wav [3.wav [4.wav]]]\n"
        "chibi-lora preview BASE yamato|mio|ADAPTER PROMPT_ID OUT.wav\n"
        "chibi-lora merge BASE ADAPTER NEW_DIRECTORY");
}
}

int main(int argc, char** argv) {
    try {
        auto start = std::chrono::steady_clock::now();
        run(argc, argv);
        auto elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - start);
        rusage usage{};
        std::cerr << "elapsed_s=" << elapsed.count();
        if (!getrusage(RUSAGE_SELF, &usage)) {
#ifdef __linux__
            // ru_maxrss can include the parent's resident set from fork before exec.
            std::ifstream status("/proc/self/status");
            for (std::string key; status >> key;) {
                if (key == "VmHWM:") {
                    long kib;
                    if (status >> kib) usage.ru_maxrss = kib;
                    break;
                }
                std::getline(status, key);
            }
#elif defined(__APPLE__)
            usage.ru_maxrss /= 1024;
#endif
            std::cerr << " peak_rss_KiB=" << usage.ru_maxrss;
        }
        std::cerr << '\n';
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "error: " << e.what() << '\n';
        return 1;
    }
}
