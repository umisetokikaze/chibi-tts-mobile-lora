#import "Recording.h"

#import <AudioToolbox/AudioToolbox.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <memory>
#include <type_traits>

namespace {

constexpr UInt32 sampleRate = 24000;
constexpr UInt32 maxSeconds = 60;
constexpr UInt32 maxFrames = sampleRate * maxSeconds;
constexpr UInt32 maxChannels = 8;
constexpr UInt32 readFrames = 4096;

using AudioFile = std::unique_ptr<std::remove_pointer_t<ExtAudioFileRef>, decltype(&ExtAudioFileDispose)>;

enum class Error : NSInteger { open = 1, format, decode, tooShort, tooLong, save };

BOOL fail(NSError **error, Error code, NSString *message, NSError *underlying = nil) {
    if (error) {
        NSDictionary *info = underlying
            ? @{NSLocalizedDescriptionKey: message, NSUnderlyingErrorKey: underlying}
            : @{NSLocalizedDescriptionKey: message};
        *error = [NSError errorWithDomain:@"ChibiRecording" code:static_cast<NSInteger>(code) userInfo:info];
    }
    return NO;
}

BOOL audioError(NSError **error, Error code, NSString *message, OSStatus status) {
    return fail(error, code, message, [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]);
}

struct WavHeader {
    char riff[4] = {'R', 'I', 'F', 'F'};
    UInt32 riffLength;
    char wave[4] = {'W', 'A', 'V', 'E'};
    char format[4] = {'f', 'm', 't', ' '};
    UInt32 formatLength = CFSwapInt32HostToLittle(16);
    UInt16 encoding = CFSwapInt16HostToLittle(1);
    UInt16 channels = CFSwapInt16HostToLittle(1);
    UInt32 rate = CFSwapInt32HostToLittle(sampleRate);
    UInt32 byteRate = CFSwapInt32HostToLittle(sampleRate * sizeof(SInt16));
    UInt16 blockSize = CFSwapInt16HostToLittle(sizeof(SInt16));
    UInt16 bits = CFSwapInt16HostToLittle(16);
    char data[4] = {'d', 'a', 't', 'a'};
    UInt32 dataLength;
};

static_assert(sizeof(WavHeader) == 44);

}  // namespace

BOOL CHConvertRecording(NSURL *source, NSURL *destination, NSError **error) {
    NSString *openMessage = @"音声ファイルを開けません。端末にダウンロードした WAV または M4A を選び直してください。";
    NSString *formatMessage = @"この音声形式には対応していません。WAV または M4A に書き出して選び直してください。";
    NSString *shortMessage = @"1秒以上の録音を選んでください。";
    NSString *longMessage = @"録音を60秒以内に切り詰めてから選び直してください。";
    NSString *saveMessage = @"学習用の音声を保存できません。空き容量を確認して再試行してください。";

    if (!source.isFileURL) return fail(error, Error::open, openMessage);
    if (!destination.isFileURL || [source.URLByStandardizingPath isEqual:destination.URLByStandardizingPath]) {
        return fail(error, Error::save, saveMessage);
    }

    ExtAudioFileRef opened = nullptr;
    OSStatus status = ExtAudioFileOpenURL((__bridge CFURLRef)source, &opened);
    AudioFile file(opened, ExtAudioFileDispose);
    if (status != noErr) return audioError(error, Error::open, openMessage, status);

    AudioStreamBasicDescription original{};
    UInt32 propertySize = sizeof(original);
    status = ExtAudioFileGetProperty(file.get(), kExtAudioFileProperty_FileDataFormat, &propertySize, &original);
    if (status != noErr) return audioError(error, Error::format, formatMessage, status);
    const UInt32 channels = original.mChannelsPerFrame;
    if (!(original.mSampleRate >= 8000 && original.mSampleRate <= 96000) || channels < 1 || channels > maxChannels) {
        return fail(error, Error::format, @"8〜96 kHz、1〜8チャンネルの録音を選んでください。");
    }

    // Check PCM duration in source frames so resampling can't hide an extra frame at 60 seconds.
    if (original.mFormatID == kAudioFormatLinearPCM) {
        SInt64 sourceFrames = 0;
        propertySize = sizeof(sourceFrames);
        status = ExtAudioFileGetProperty(file.get(), kExtAudioFileProperty_FileLengthFrames, &propertySize, &sourceFrames);
        if (status != noErr) return audioError(error, Error::format, formatMessage, status);
        const double sourceSeconds = static_cast<double>(sourceFrames) / original.mSampleRate;
        if (sourceSeconds < 1) return fail(error, Error::tooShort, shortMessage);
        if (sourceSeconds > maxSeconds) return fail(error, Error::tooLong, longMessage);
    }

    const UInt32 bytesPerFrame = channels * sizeof(SInt16);
    const AudioStreamBasicDescription pcm = {
        sampleRate, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        bytesPerFrame, 1, bytesPerFrame, channels, 16, 0
    };
    status = ExtAudioFileSetProperty(file.get(), kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm);
    if (status != noErr) return audioError(error, Error::format, formatMessage, status);

    NSMutableData *wav = [NSMutableData dataWithLength:sizeof(WavHeader)];
    std::array<SInt16, readFrames * maxChannels> interleaved;
    std::array<UInt16, readFrames> mono;
    UInt32 totalFrames = 0;
    for (;;) {
        UInt32 frames = std::min(readFrames, maxFrames - totalFrames + 1);
        AudioBufferList buffers = {1, {{channels, frames * bytesPerFrame, interleaved.data()}}};
        status = ExtAudioFileRead(file.get(), &frames, &buffers);
        if (status != noErr) {
            return audioError(error, Error::decode,
                              @"録音を最後まで読み込めません。再生できる WAV または M4A を選び直してください。", status);
        }
        if (frames == 0) break;
        if (frames > maxFrames - totalFrames) return fail(error, Error::tooLong, longMessage);

        for (UInt32 frame = 0; frame < frames; ++frame) {
            int sum = 0;
            for (UInt32 channel = 0; channel < channels; ++channel) {
                sum += interleaved[frame * channels + channel];
            }
            mono[frame] = CFSwapInt16HostToLittle(static_cast<UInt16>(sum / static_cast<int>(channels)));
        }
        [wav appendBytes:mono.data() length:frames * sizeof(SInt16)];
        totalFrames += frames;
    }
    if (totalFrames < sampleRate) return fail(error, Error::tooShort, shortMessage);

    WavHeader header{};
    header.riffLength = CFSwapInt32HostToLittle(static_cast<UInt32>(wav.length - 8));
    header.dataLength = CFSwapInt32HostToLittle(totalFrames * sizeof(SInt16));
    std::memcpy(wav.mutableBytes, &header, sizeof(header));
    NSError *writeError = nil;
    if (![wav writeToURL:destination options:NSDataWritingAtomic error:&writeError]) {
        return fail(error, Error::save, saveMessage, writeError);
    }
    return YES;
}
