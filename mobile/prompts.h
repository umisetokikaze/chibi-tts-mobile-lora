#pragma once
#include "forward.h"
#include <sstream>
#include <stdexcept>

namespace chibi {
struct Prompt { const char* text; const char* phones; };
inline constexpr Prompt prompts[] = {
    {"今日は青い空が広がっています。",
     "ky1 o1 o2 w2 a2 # a1 o3 i1 # s1 o1 r2 a2 g2 a2 # h1 i1 r2 o2 g2 a2 cl2 t2 e2 i2 m2 a3 s1 U1"},
    {"駅の前で友達と待ち合わせました。",
     "e3 k1 i1 n1 o1 # m1 a1 e3 d1 e1 # t1 o1 m2 o2 d2 a2 ch2 i2 t2 o2 # m1 a1 ch2 i2 a2 w2 a2 s2 e2 m2 a3 sh1 I1 t1 a1"},
    {"風が吹くと木の葉が静かに揺れます。",
     "k1 a1 z2 e2 g2 a2 # f1 U1 k3 u3 t1 o1 # k1 o1 n2 o2 h3 a3 g1 a1 # sh3 i3 z1 u1 k1 a1 n1 i1 # y1 u1 r2 e2 m3 a3 s1 U1"},
    {"温かいお茶を飲んで、少し休みましょう。",
     "a1 t2 a2 t2 a2 k3 a3 i1 # o1 ch2 a2 o2 # n3 o3 N1 d1 e1 _ s1 U1 k2 o2 sh3 i3 # y1 a1 s2 u2 m2 i2 m2 a2 sh3 o3 o1"},
    {"窓を開けると、遠くに海が見えました。",
     "m3 a3 d1 o1 o1 # a1 k2 e2 r2 u2 t2 o2 _ t1 o1 o2 k3 u3 n1 i1 # u3 m1 i1 g1 a1 # m1 i1 e2 m2 a3 sh1 I1 t1 a1"}
};

inline States render(const Weights& w, int voice, int id, bool run_decoder = true) {
    if (id < 1 || id > int(std::size(prompts))) throw std::invalid_argument("unknown prompt");
    static const std::vector<std::string> symbols = {
        "<pad>", "<bos>", "<eos>", "#", "<unk>", "_", "?", "!", "a", "i", "u", "e", "o",
        "A", "I", "U", "E", "O", "k", "g", "s", "z", "t", "d", "n", "h", "b", "p", "m",
        "y", "r", "w", "f", "j", "v", "N", "cl", "sh", "ch", "ts", "ky", "gy", "hy", "by",
        "py", "my", "ny", "ry", "fy", "ty", "dy", "kw", "gw"
    };
    std::vector<int> tokens{1}, stress{0};
    std::istringstream in(prompts[id - 1].phones);
    for (std::string s; in >> s;) {
        int pitch = 0;
        if (s != "#" && s != "_") {
            pitch = s.back() - '0';
            s.pop_back();
        }
        size_t index = 0;
        while (symbols.at(index) != s) ++index;
        tokens.push_back(index);
        stress.push_back(pitch);
    }
    tokens.insert(tokens.end(), {5, 2});
    stress.insert(stress.end(), {0, 0});
    return forward(w, voice, tokens, stress, {}, run_decoder);
}
}
