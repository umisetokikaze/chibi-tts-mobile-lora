#import "../Recording.h"

#import <AudioToolbox/AudioToolbox.h>

#include "../../audio_features.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

void check(bool ok, const char *message) {
    if (ok) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}

void makeRecording(NSURL *url, UInt32 rate, UInt32 frames, bool aac, bool signalOnLeft) {
    constexpr UInt32 block = 4096;
    const AudioStreamBasicDescription pcm = {
        static_cast<Float64>(rate), kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        4, 1, 4, 2, 16, 0
    };
    AudioStreamBasicDescription format = pcm;
    if (aac) {
        format = {};
        format.mSampleRate = rate;
        format.mFormatID = kAudioFormatMPEG4AAC;
        format.mChannelsPerFrame = 2;
        UInt32 size = sizeof(format);
        check(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nullptr, &size, &format) == noErr,
              "AAC fixture format");
    }

    ExtAudioFileRef file = nullptr;
    check(ExtAudioFileCreateWithURL((__bridge CFURLRef)url, aac ? kAudioFileM4AType : kAudioFileWAVEType,
                                    &format, nullptr, kAudioFileFlags_EraseFile, &file) == noErr,
          "create fixture");
    if (aac) {
        const UInt32 codec = kAppleSoftwareAudioCodecManufacturer;
        check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_CodecManufacturer, sizeof(codec), &codec) == noErr,
              "use software AAC encoder");
    }
    check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm) == noErr,
          "fixture PCM format");

    std::array<SInt16, block * 2> samples{};
    for (UInt32 start = 0; start < frames; start += block) {
        const UInt32 count = std::min(block, frames - start);
        for (UInt32 i = 0; i < count; ++i) {
            const double angle = 2 * 3.141592653589793 * 1000 * (start + i) / rate;
            samples[2 * i + (signalOnLeft ? 0 : 1)] = static_cast<SInt16>(6000 * std::sin(angle));
        }
        AudioBufferList audio = {1, {{2, count * pcm.mBytesPerFrame, samples.data()}}};
        check(ExtAudioFileWrite(file, count, &audio) == noErr, "write fixture audio");
    }
    check(ExtAudioFileDispose(file) == noErr, "close fixture");
}

void convertAndCheck(NSURL *source, NSURL *destination, UInt32 expectedFrames, bool aac = false) {
    NSError *error = nil;
    if (!CHConvertRecording(source, destination, &error)) {
        check(false, error.localizedDescription.UTF8String);
    }
    NSData *wav = [NSData dataWithContentsOfURL:destination];
    constexpr NSUInteger headerSize = 44;
    constexpr NSUInteger sampleSize = sizeof(SInt16);
    check(wav.length >= headerSize + 24000 * sampleSize, "at least one second of WAV data");
    const auto *bytes = static_cast<const unsigned char *>(wav.bytes);
    check(std::memcmp(bytes, "RIFF", 4) == 0 && std::memcmp(bytes + 8, "WAVE", 4) == 0, "RIFF/WAVE header");
    const auto actualFrames = (wav.length - headerSize) / sampleSize;
    if (aac) {
        check(std::abs(static_cast<double>(actualFrames) - expectedFrames) < 2400, "AAC duration");
    } else {
        check(actualFrames == expectedFrames, "PCM duration");
    }

    double energy = 0;
    constexpr UInt32 inspectedFrames = 2400;
    for (UInt32 i = 0; i < inspectedFrames; ++i) {
        SInt16 sample = 0;
        std::memcpy(&sample, bytes + headerSize + (12000 + i) * sampleSize, sampleSize);
        energy += static_cast<double>(sample) * sample;
    }
    const double rms = std::sqrt(energy / inspectedFrames);
    check(rms > 1800 && rms < 2450, "both stereo channels contribute equally to the mono signal");
}

}  // namespace

int main() {
    @autoreleasepool {
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *files = NSFileManager.defaultManager;
        check([files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil],
              "create fixture directory");
        NSURL *root = [NSURL fileURLWithPath:directory isDirectory:YES];
        NSURL *wav = [root URLByAppendingPathComponent:@"input.wav"];
        NSURL *m4a = [root URLByAppendingPathComponent:@"input.m4a"];
        NSURL *output = [root URLByAppendingPathComponent:@"training.wav"];

        makeRecording(wav, 44100, 44100, false, false);
        convertAndCheck(wav, output, 24000);
        check(!chibi::analyze(output.fileSystemRepresentation).energy.empty(), "trainer reads the WAV");

        makeRecording(wav, 48000, 48000 * 60, false, true);
        convertAndCheck(wav, output, 24000 * 60);
        makeRecording(m4a, 44100, 2 * 44100, true, true);
        convertAndCheck(m4a, output, 48000, true);

        NSData *previous = [NSData dataWithContentsOfURL:output];
        NSError *error = nil;
        makeRecording(wav, 48000, 48000 - 1, false, true);
        check(!CHConvertRecording(wav, output, &error) && error, "reject just under one second");
        error = nil;
        makeRecording(wav, 48000, 48000 * 60 + 1, false, true);
        check(!CHConvertRecording(wav, output, &error) && error, "reject just over 60 seconds");
        error = nil;
        check(!CHConvertRecording([root URLByAppendingPathComponent:@"missing.wav"], output, &error) && error,
              "reject a missing recording");
        check([previous isEqualToData:[NSData dataWithContentsOfURL:output]], "failed conversion preserves output");
        check([files removeItemAtURL:root error:nil], "remove fixture directory");
    }
}
