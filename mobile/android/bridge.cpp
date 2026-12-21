#include "../prompts.h"
#include "../train.h"
#include "../vocoder.h"
#include <jni.h>
#include <stdexcept>

extern "C" JNIEXPORT jint JNICALL
Java_local_chibi_voice_Trainer_run(JNIEnv* env, jclass, jstring root, jint selected) {
    const char* chars = env->GetStringUTFChars(root, nullptr);
    if (!chars) return -1;
    std::string dir(chars);
    env->ReleaseStringUTFChars(root, chars);
    try {
        using namespace chibi;
        if (selected < -1 || selected > 1) throw std::invalid_argument("invalid voice");
        auto w = load_base(dir);
        auto a = train(w, selected, {dir + "/input.wav"}, false);
        save_adapter(dir + "/voice.safetensors", a);
        auto original = render(w, a.voice, 5);
        save_audio(dir + "/before.wav", vocode(w, a.voice, original));
        apply_pitch(w, a);
        apply_timbre(w, a);
        save_audio(dir + "/after.wav", vocode(w, a.voice, render(w, a.voice, 5)));
        merge(dir, dir + "/model", w, a.voice);
        return a.voice;
    } catch (const std::exception& error) {
        env->ThrowNew(env->FindClass("java/io/IOException"), error.what());
        return -1;
    }
}
