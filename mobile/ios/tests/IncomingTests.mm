#import "../Incoming.h"

#import <AudioToolbox/AudioToolbox.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static void check(bool ok, const char *message) {
    if (ok) return;
    std::fprintf(stderr, "%s\n", message);
    std::exit(1);
}

static void waitFor(BOOL (^condition)(void), const char *message) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    check(condition(), message);
}

static void makeRecording(NSURL *url, bool aac) {
    constexpr UInt32 block = 4096;
    const AudioStreamBasicDescription pcm = {
        48000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        4, 1, 4, 2, 16, 0
    };
    AudioStreamBasicDescription format = pcm;
    if (aac) {
        format = {};
        format.mSampleRate = pcm.mSampleRate;
        format.mFormatID = kAudioFormatMPEG4AAC;
        format.mChannelsPerFrame = pcm.mChannelsPerFrame;
        UInt32 size = sizeof(format);
        check(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nullptr, &size, &format) == noErr,
              "AAC fixture format");
    }
    ExtAudioFileRef file = nullptr;
    check(ExtAudioFileCreateWithURL((__bridge CFURLRef)url, aac ? kAudioFileM4AType : kAudioFileWAVEType,
                                    &format, nullptr, kAudioFileFlags_EraseFile, &file) == noErr,
          "create recording fixture");
    if (aac) {
        const UInt32 codec = kAppleSoftwareAudioCodecManufacturer;
        check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_CodecManufacturer, sizeof(codec), &codec) == noErr,
              "use software AAC encoder");
    }
    check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm) == noErr,
          "fixture PCM format");
    std::array<SInt16, block * 2> samples{};
    AudioBufferList audio = {1, {{2, sizeof(samples), samples.data()}}};
    for (int i = 0; i < 24; ++i) {
        check(ExtAudioFileWrite(file, block, &audio) == noErr, "write recording fixture");
    }
    check(ExtAudioFileDispose(file) == noErr, "close recording fixture");
}

@interface TemporaryProvider : NSItemProvider
@property(nonatomic, copy) NSArray<NSString *> *types;
@property(nonatomic, copy) NSString *requestedType;
@property(nonatomic, strong) NSURL *representation;
@property(nonatomic, strong) NSError *failure;
@property(nonatomic) BOOL removeAfterCallback;
@property(nonatomic, strong) dispatch_semaphore_t gate;
@property(atomic, strong) NSProgress *request;
@property(atomic) BOOL callbackReturned;
@end

@implementation TemporaryProvider

- (NSArray<NSString *> *)registeredTypeIdentifiers {
    return self.types;
}

- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)identifier
                                      completionHandler:(void (^)(NSURL *url, NSError *error))completion {
    check([identifier isEqualToString:self.requestedType], "request the concrete audio type");
    self.request = [NSProgress discreteProgressWithTotalUnitCount:1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (self.gate) dispatch_semaphore_wait(self.gate, DISPATCH_TIME_FOREVER);
        completion(self.representation, self.failure);
        if (self.removeAfterCallback) {
            check([NSFileManager.defaultManager removeItemAtURL:self.representation error:nil],
                  "provider still owns its temporary source");
        }
        self.callbackReturned = YES;
    });
    return self.request;
}

@end

static TemporaryProvider *provider(NSString *type, NSURL *url) {
    TemporaryProvider *item = [TemporaryProvider new];
    item.types = @[type];
    item.requestedType = type;
    item.representation = url;
    return item;
}

static NSArray<NSExtensionItem *> *items(NSArray<NSItemProvider *> *providers) {
    NSExtensionItem *item = [NSExtensionItem new];
    item.attachments = providers;
    return @[item];
}

static void checkActivation(void) {
    NSURL *url = [NSURL fileURLWithPath:@"Share-Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    NSString *rule = info[@"NSExtension"][@"NSExtensionAttributes"][@"NSExtensionActivationRule"];
    check(rule.length, "share activation predicate");
    NSPredicate *predicate = [NSPredicate predicateWithFormat:rule argumentArray:@[]];
    auto matches = [predicate](NSArray *selection) {
        return [predicate evaluateWithObject:@{@"extensionItems": selection}];
    };
    NSItemProvider *audio = provider(@"com.apple.m4a-audio", nil);
    NSItemProvider *wav = provider(UTTypeWAV.identifier, nil);
    NSItemProvider *note = provider(UTTypePlainText.identifier, nil);
    NSItemProvider *image = provider(UTTypeJPEG.identifier, nil);
    check(matches(items(@[audio])) && matches(items(@[wav, note])), "one recording with optional note");
    check(matches([items(@[audio]) arrayByAddingObjectsFromArray:items(@[note])]), "separate note");
    check(!matches(@[]) && !matches(items(@[note])) && !matches(items(@[audio, image])),
          "hide for empty, text and mixed shares");
    check(!matches(items(@[audio, wav])) &&
          !matches([items(@[audio]) arrayByAddingObjectsFromArray:items(@[wav])]) &&
          !matches([items(@[audio]) arrayByAddingObjectsFromArray:items(@[wav, wav])]),
          "hide for multiple recordings");
    check(!matches(items(@[provider(UTTypeFileURL.identifier, nil)])), "hide for generic file links");
}

static void checkWAV(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url];
    check(data.length > 48044, "recording includes samples");
    const auto *bytes = static_cast<const unsigned char *>(data.bytes);
    check(std::memcmp(bytes, "RIFF", 4) == 0 && std::memcmp(bytes + 8, "WAVE", 4) == 0, "normalized WAV header");
    check(bytes[20] == 1 && bytes[21] == 0 && bytes[22] == 1 && bytes[23] == 0 &&
          bytes[24] == 0xc0 && bytes[25] == 0x5d && bytes[26] == 0 && bytes[27] == 0 &&
          bytes[34] == 16 && bytes[35] == 0,
          "normalized mono 24 kHz PCM16 WAV");
}

static void checkFailure(NSProgress *(^load)(void (^)(CHIncoming *, NSError *)), NSString *privatePath) {
    __block BOOL done = NO;
    load(^(CHIncoming *recording, NSError *error) {
        check(NSThread.isMainThread, "error callback is on main");
        check(!recording && error, "invalid input returns an error");
        check(error.userInfo.count == 1 && error.userInfo[NSLocalizedDescriptionKey] != nil &&
              ![error.localizedDescription containsString:privatePath], "error omits source paths and system errors");
        done = YES;
    });
    check(!done, "error callback is asynchronous");
    waitFor(^{ return done; }, "invalid input finishes");
}

static void checkCancelled(NSURL *url) {
    __block NSUInteger directCalls = 0;
    NSProgress *direct = [CHIncoming loadURL:url completion:^(CHIncoming *recording, NSError *error) {
        check(NSThread.isMainThread && !recording && !error, "immediate URL cancellation");
        ++directCalls;
    }];
    [direct cancel];
    waitFor(^{ return directCalls > 0; }, "immediately cancelled URL finishes");

    TemporaryProvider *pending = provider(UTTypeWAV.identifier, url);
    pending.gate = dispatch_semaphore_create(0);
    __block NSUInteger providerCalls = 0;
    NSProgress *load = [CHIncoming loadItems:items(@[pending]) completion:^(CHIncoming *recording, NSError *error) {
        check(NSThread.isMainThread && !recording && !error, "pending provider cancellation");
        ++providerCalls;
    }];
    waitFor(^{ return pending.request != nil; }, "provider started its request");
    [load cancel];
    waitFor(^{ return providerCalls > 0 && pending.request.cancelled; }, "cancellation propagates to the provider");
    dispatch_semaphore_signal(pending.gate);
    waitFor(^{ return pending.callbackReturned; }, "late provider callback returns");
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    check(directCalls == 1 && providerCalls == 1, "cancelled loads each finish exactly once");
}

int main() {
    @autoreleasepool {
        checkActivation();
        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *temporary = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        NSURL *root = [temporary URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        check([files createDirectoryAtURL:root withIntermediateDirectories:NO attributes:nil error:nil],
              "create incoming test directory");
        NSURL *wav = [root URLByAppendingPathComponent:@"端末の録音.wav"];
        NSURL *m4a = [root URLByAppendingPathComponent:@"temporary.m4a"];
        makeRecording(wav, false);
        makeRecording(m4a, true);

        NSURL *sharedWAV;
        @autoreleasepool {
            TemporaryProvider *audio = provider(@"com.apple.m4a-audio", m4a);
            audio.types = @[UTTypeAudio.identifier, @"com.apple.m4a-audio"];
            audio.suggestedName = @"ボイスメモ.m4a";
            audio.removeAfterCallback = YES;
            NSItemProvider *text = [[NSItemProvider alloc] initWithItem:@"メモ" typeIdentifier:UTTypePlainText.identifier];
            __block CHIncoming *received = nil;
            [CHIncoming loadItems:items(@[text, audio]) completion:^(CHIncoming *recording, NSError *error) {
                check(NSThread.isMainThread && recording && !error, "receive the M4A share on main");
                received = recording;
            }];
            waitFor(^{ return received && audio.callbackReturned; }, "receive share after its temporary source expires");
            check([received.displayName isEqualToString:audio.suggestedName], "use the suggested recording name");
            check(![files fileExistsAtPath:m4a.path], "provider source expired");
            sharedWAV = received.url;
            checkWAV(sharedWAV);
            received = nil;
        }
        waitFor(^{ return ![files fileExistsAtPath:sharedWAV.path]; }, "owned recording is deleted when released");

        __block BOOL opened = NO;
        [CHIncoming loadURL:wav completion:^(CHIncoming *recording, NSError *error) {
            check(NSThread.isMainThread && recording && !error, "open local WAV on main");
            check([recording.displayName isEqualToString:wav.lastPathComponent], "use the original file name");
            check(![recording.url isEqual:wav], "Open In gets a private WAV");
            checkWAV(recording.url);
            opened = YES;
        }];
        waitFor(^{ return opened; }, "local Open In finishes");

        NSItemProvider *file = [NSItemProvider new];
        [file registerFileRepresentationForTypeIdentifier:UTTypeWAV.identifier fileOptions:0
                                               visibility:NSItemProviderRepresentationVisibilityAll
                                              loadHandler:^NSProgress *(void (^supply)(NSURL *, BOOL, NSError *)) {
            supply(wav, NO, nil);
            return nil;
        }];
        __block BOOL delivered = NO;
        [CHIncoming loadItems:items(@[file]) completion:^(CHIncoming *recording, NSError *error) {
            check(NSThread.isMainThread && recording && !error, "receive a system file representation");
            checkWAV(recording.url);
            delivered = YES;
        }];
        waitFor(^{ return delivered; }, "system provider finishes");

        TemporaryProvider *first = provider(UTTypeWAV.identifier, wav);
        TemporaryProvider *second = provider(UTTypeWAV.identifier, wav);
        TemporaryProvider *image = provider(UTTypeJPEG.identifier, nil);
        TemporaryProvider *generic = provider(UTTypeFileURL.identifier, wav);
        for (NSArray<NSItemProvider *> *selection in @[@[], @[first, second], @[first, image], @[generic]]) {
            checkFailure(^NSProgress *(void (^completion)(CHIncoming *, NSError *)) {
                return [CHIncoming loadItems:items(selection) completion:completion];
            }, root.path);
        }
        check(!first.request && !second.request && !image.request && !generic.request,
              "reject invalid selections before requesting provider data");

        TemporaryProvider *failed = provider(UTTypeWAV.identifier, nil);
        failed.failure = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoPermissionError
                                        userInfo:@{NSLocalizedDescriptionKey:wav.path, NSURLErrorKey:wav}];
        checkFailure(^NSProgress *(void (^completion)(CHIncoming *, NSError *)) {
            return [CHIncoming loadItems:items(@[failed]) completion:completion];
        }, root.path);
        NSURL *invalid = [root URLByAppendingPathComponent:@"invalid.wav"];
        check([@"文字データ" writeToURL:invalid atomically:YES encoding:NSUTF8StringEncoding error:nil],
              "create invalid audio fixture");
        for (NSURL *url in @[invalid, root, [NSURL URLWithString:@"https://example.com/private.wav"],
                             [NSURL URLWithString:@"file://example.com/private.wav"]]) {
            checkFailure(^NSProgress *(void (^completion)(CHIncoming *, NSError *)) {
                return [CHIncoming loadURL:url completion:completion];
            }, root.path);
        }
        checkCancelled(wav);
        check([files fileExistsAtPath:wav.path], "Open In never deletes the original");
        check([files removeItemAtURL:root error:nil], "remove incoming test directory");
    }
}
