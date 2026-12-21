#import "Training.h"
#import "Incoming.h"
#import "Recording.h"
#include "Session.h"
#include "../prompts.h"
#include <stdexcept>
#include <string_view>

namespace {

#ifdef CH_SHARE_EXTENSION
constexpr bool temporary = true;
#else
constexpr bool temporary = false;
#endif

NSURL *storage() {
    if (temporary)
        return [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:@"ChibiShare" isDirectory:YES];
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"ChibiVoice" isDirectory:YES];
}

NSURL *manifest() {
    return [storage() URLByAppendingPathComponent:@"result.plist"];
}

NSError *problem(NSString *message) {
    return [NSError errorWithDomain:@"ChibiVoice" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}

NSError *explain(std::string_view detail) {
    if (detail.find("timing mismatch") != detail.npos || detail.find("paired prompt too long") != detail.npos)
        return problem(@"例文と録音の長さが合いません。1文につき1ファイルにし、前後の無音を短くしてください。");
    if (detail.find("pitch too far") != detail.npos)
        return problem(@"ベースと録音の声の高さが離れています。別のベースを選ぶか、自動でお試しください。");
    if (detail.find("voiced") != detail.npos)
        return problem(@"声を十分に検出できませんでした。雑音や長い無音を避け、はっきり話した録音をお試しください。");
    if (detail.find("model.safetensors") != detail.npos || detail.find("config.json") != detail.npos ||
        detail.find("v0.1.0") != detail.npos)
        return problem(@"同梱モデルを読み込めません。元の chibi-tts-small を含むアプリを使用してください。");
    return problem(@"学習結果を作成できませんでした。空き容量を確認し、もう一度お試しください。");
}

BOOL importAudio(NSURL *source, NSURL *wav, NSError **error) {
    BOOL accessed = [source startAccessingSecurityScopedResource];
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    __block NSError *audioError = nil;
    __block BOOL converted = NO;
    NSError *coordinationError = nil;
    [coordinator coordinateReadingItemAtURL:source options:NSFileCoordinatorReadingWithoutChanges
                                      error:&coordinationError byAccessor:^(NSURL *local) {
        converted = CHConvertRecording(local, wav, &audioError);
    }];
    if (accessed) [source stopAccessingSecurityScopedResource];
    if (!converted) *error = audioError ?: coordinationError ?: problem(@"録音を開けませんでした。");
    return converted;
}

void cleanStale(NSURL *keep) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSArray *keys = temporary ? @[NSURLCreationDateKey] : nil;
    for (NSURL *url in [files contentsOfDirectoryAtURL:storage() includingPropertiesForKeys:keys
                                              options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
        if (![url.lastPathComponent hasPrefix:@"run-"] ||
            (keep && [url.lastPathComponent isEqualToString:keep.lastPathComponent])) continue;
        if (temporary) {
            // Another host may still be previewing or exporting a recent result.
            NSDate *created = [url resourceValuesForKeys:keys error:nil][NSURLCreationDateKey];
            if (!created || created.timeIntervalSinceNow > -24 * 60 * 60) continue;
        }
        [files removeItemAtURL:url error:nil];
    }
}

struct Cancelled {};
}

@interface CHResult ()
@property(nonatomic, readwrite) NSURL *folder;
@property(nonatomic, readwrite) NSString *voice;
@property(nonatomic, readwrite) NSTimeInterval seconds;
@end

@implementation CHResult

+ (instancetype)latest {
    if (temporary) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ cleanStale(nil); });
        return nil;
    }
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:manifest() error:nil];
    NSString *name = info[@"folder"];
    if (!info) {
        if (![NSFileManager.defaultManager fileExistsAtPath:manifest().path]) cleanStale(nil);
        return nil;
    }
    if (![name isKindOfClass:NSString.class] || ![name hasPrefix:@"run-"] ||
        ![name isEqualToString:name.lastPathComponent] ||
        ![@[@"yamato", @"mio"] containsObject:info[@"voice"]] ||
        ![info[@"seconds"] isKindOfClass:NSNumber.class]) return nil;
    NSURL *folder = [storage() URLByAppendingPathComponent:name isDirectory:YES];
    for (NSString *file in @[@"before.wav", @"after.wav", @"voice.safetensors", @"chibi-voice.zip"]) {
        if (![[folder URLByAppendingPathComponent:file] checkResourceIsReachableAndReturnError:nil]) return nil;
    }
    CHResult *result = [CHResult new];
    result.folder = folder;
    result.voice = info[@"voice"];
    result.seconds = [info[@"seconds"] doubleValue];
    cleanStale(folder);
    return result;
}

- (BOOL)erase:(NSError **)error {
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files removeItemAtURL:self.folder error:error]) return NO;
    if (!temporary) [files removeItemAtURL:manifest() error:nil];
    return YES;
}

- (void)dealloc {
    if (temporary && _folder) [NSFileManager.defaultManager removeItemAtURL:_folder error:nil];
}
@end

NSArray<NSString *> *CHPrompts(void) {
    NSMutableArray *sentences = [NSMutableArray array];
    for (const auto& prompt : chibi::prompts)
        [sentences addObject:[NSString stringWithUTF8String:prompt.text]];
    return sentences;
}

static CHResult *run(NSArray<NSURL *> *sources, CHIncoming *recording, BOOL paired, NSURL *work, NSInteger selectedVoice,
                     NSProgress *job, CHStep step, NSError **error) {
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    NSFileManager *files = NSFileManager.defaultManager;
    NSDictionary *attrs = @{NSFileProtectionKey:temporary ? NSFileProtectionComplete : NSFileProtectionCompleteUntilFirstUserAuthentication};
    NSURL *root = storage();
    if (![files createDirectoryAtURL:root withIntermediateDirectories:YES attributes:attrs error:error] ||
        (!temporary && ![root setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:error]) ||
        ![files createDirectoryAtURL:work withIntermediateDirectories:NO attributes:attrs error:error]) return nil;

    NSMutableArray<NSURL *> *inputs = [NSMutableArray array];
    CHResult *result = [CHResult new];
    try {
        std::vector<std::string> clips;
        if (job.cancelled) return nil;
        // The provider's callback already normalized this clip. Its owner outlives the session.
        if (recording) clips.emplace_back(recording.url.fileSystemRepresentation);
        for (NSURL *source in sources) {
            if (job.cancelled) return nil;
            NSUInteger index = inputs.count + 1;
            NSString *name = [NSString stringWithFormat:@"input-%lu.wav", (unsigned long)index];
            NSURL *wav = [work URLByAppendingPathComponent:name];
            NSError *conversionError = nil;
            BOOL converted;
            @autoreleasepool {
                converted = importAudio(source, wav, &conversionError);
            }
            if (!converted) {
                *error = paired ? problem([NSString stringWithFormat:@"%lu文目の録音を確認してください。%@",
                                           (unsigned long)index, conversionError.localizedDescription]) : conversionError;
                return nil;
            }
            [inputs addObject:wav];
            clips.emplace_back(wav.fileSystemRepresentation);
        }
        const auto progress = [job, step](int phase, int completed, int total) {
            if (job.cancelled) throw Cancelled{};
            CHStep report = step;
            float fraction = (phase + float(completed) / total) / 5;
            dispatch_async(dispatch_get_main_queue(), ^{ report(phase, fraction); });
        };
        int voice = chibi::run_session(NSBundle.mainBundle.resourceURL.fileSystemRepresentation,
                                       work.fileSystemRepresentation, (int)selectedVoice, clips, paired, progress);
        result.voice = voice == 0 ? @"yamato" : @"mio";
    } catch (const Cancelled&) {
        return nil;
    } catch (const std::exception& e) {
        *error = explain(e.what());
        return nil;
    }
    for (NSURL *wav in inputs)
        if (![files removeItemAtURL:wav error:error]) return nil;
    if (job.cancelled) return nil;
    result.folder = work;
    result.seconds = NSProcessInfo.processInfo.systemUptime - started;
    if (temporary) return result;

    // Switch only after the new export and both previews are complete.
    NSDictionary *info = @{@"folder":work.lastPathComponent, @"voice":result.voice, @"seconds":@(result.seconds)};
    if (![info writeToURL:manifest() error:error]) return nil;
    cleanStale(work);
    return result;
}

static NSProgress *launch(NSArray<NSURL *> *sources, CHIncoming *recording, BOOL paired,
                          NSInteger selectedVoice, CHStep step, CHDone done) {
    NSProgress *job = [NSProgress progressWithTotalUnitCount:1000];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *name = [@"run-" stringByAppendingString:NSUUID.UUID.UUIDString];
            NSURL *work = [storage() URLByAppendingPathComponent:name isDirectory:YES];
            NSError *error = nil;
            CHResult *result = run(sources, recording, paired, work, selectedVoice, job, step, &error);
            if (!result) [NSFileManager.defaultManager removeItemAtURL:work error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ done(result, error); });
        }
    });
    return job;
}

NSProgress *CHTrain(NSArray<NSURL *> *sources, BOOL paired, NSInteger selectedVoice, CHStep step, CHDone done) {
    return launch(sources, nil, paired, selectedVoice, step, done);
}

NSProgress *CHTrainIncoming(CHIncoming *recording, NSInteger selectedVoice, CHStep step, CHDone done) {
    return launch(@[], recording, NO, selectedVoice, step, done);
}
