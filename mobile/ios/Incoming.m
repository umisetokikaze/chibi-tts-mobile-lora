#import "Incoming.h"
#import "Recording.h"

#import <TargetConditionals.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

typedef void (^CHIncomingCompletion)(CHIncoming * _Nullable recording, NSError * _Nullable error);

typedef NS_ENUM(NSInteger, CHIncomingError) {
    CHIncomingInvalidSelection = 1,
    CHIncomingUnreadableFile,
    CHIncomingTemporaryStorage,
};

static NSError *CHIncomingProblem(CHIncomingError code, NSString *message) {
    return [NSError errorWithDomain:@"ChibiIncoming" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}

static NSError *CHIncomingReadError(void) {
    return CHIncomingProblem(CHIncomingUnreadableFile,
                             @"音声ファイルを開けません。端末で再生できる録音を選び直してください。");
}

static BOOL CHLocalFileURL(NSURL *url) {
    return url.isFileURL && (!url.host.length || [url.host caseInsensitiveCompare:@"localhost"] == NSOrderedSame);
}

@interface CHIncomingLoad : NSObject
@property(nonatomic, readonly) NSProgress *progress;
- (instancetype)initWithCompletion:(CHIncomingCompletion)completion coordinator:(NSFileCoordinator *)coordinator;
- (void)trackProviderProgress:(NSProgress *)providerProgress;
- (void)finishWithRecording:(CHIncoming *)recording error:(NSError *)error;
@end

@implementation CHIncomingLoad {
    CHIncomingCompletion _completion;
    NSProgress *_providerProgress;
}

- (instancetype)initWithCompletion:(CHIncomingCompletion)completion coordinator:(NSFileCoordinator *)coordinator {
    self = [super init];
    if (self) {
        _completion = [completion copy];
        _progress = [NSProgress discreteProgressWithTotalUnitCount:1];
        __weak CHIncomingLoad *load = self;
        _progress.cancellationHandler = ^{
            [coordinator cancel];
            [load finishWithRecording:nil error:nil];
        };
    }
    return self;
}

- (void)trackProviderProgress:(NSProgress *)providerProgress {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.progress.cancelled) [providerProgress cancel];
        else if (self->_completion) self->_providerProgress = providerProgress;
    });
}

- (void)finishWithRecording:(CHIncoming *)recording error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        CHIncomingCompletion completion = self->_completion;
        if (!completion) return;
        self->_completion = nil;
        NSProgress *providerProgress = self->_providerProgress;
        self->_providerProgress = nil;
        self.progress.cancellable = NO;
        if (!self.progress.cancelled) self.progress.completedUnitCount = 1;
        self.progress.cancellationHandler = nil;
        if (self.progress.cancelled) {
            [providerProgress cancel];
            completion(nil, nil);
        } else {
            completion(recording, error);
        }
    });
}

@end

@interface CHIncoming ()
- (instancetype)initWithDirectory:(NSURL *)directory displayName:(NSString *)displayName;
@end

static NSString *CHAudioIdentifier(NSArray<NSString *> *identifiers) {
    NSString *generic = nil;
    for (NSString *identifier in identifiers) {
        if ([identifier isEqualToString:UTTypeAudio.identifier]) {
            generic = identifier;
            continue;
        }
        UTType *type = [UTType typeWithIdentifier:identifier];
        if ([type conformsToType:UTTypeAudio] || [identifier isEqualToString:@"com.apple.m4a-audio"]) return identifier;
    }
    return generic;
}

static BOOL CHIsAncillaryText(NSArray<NSString *> *identifiers) {
    BOOL hasText = NO;
    for (NSString *identifier in identifiers) {
        UTType *type = [UTType typeWithIdentifier:identifier];
        if ([type conformsToType:UTTypeText]) hasText = YES;
        else if (![type isEqual:UTTypeItem] && ![type isEqual:UTTypeContent] && ![type isEqual:UTTypeData]) return NO;
    }
    return hasText;
}

static NSString *CHRecordingName(NSString *suggestedName, NSURL *source) {
    NSString *name = suggestedName.length ? suggestedName.lastPathComponent : source.lastPathComponent;
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length || [name isEqualToString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."]) {
        return @"共有された録音";
    }
    return name;
}

static NSURL *CHIncomingDirectory(void) {
    NSURL *temporary = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    return [temporary URLByAppendingPathComponent:@"chibi-incoming" isDirectory:YES];
}

static void CHCleanIncomingFiles(NSDate *cutoff) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *files = NSFileManager.defaultManager;
        NSArray *keys = cutoff ? @[NSURLIsDirectoryKey, NSURLCreationDateKey] : @[NSURLIsDirectoryKey];
        for (NSURL *url in [files contentsOfDirectoryAtURL:CHIncomingDirectory() includingPropertiesForKeys:keys
                                                  options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            if (![[NSUUID alloc] initWithUUIDString:url.lastPathComponent]) continue;
            NSDictionary *values = [url resourceValuesForKeys:keys error:nil];
            if (![values[NSURLIsDirectoryKey] boolValue]) continue;
            NSDate *created = values[NSURLCreationDateKey];
            if (!cutoff || (created && [created compare:cutoff] == NSOrderedAscending)) {
                [files removeItemAtURL:url error:nil];
            }
        }
    });
}

static CHIncoming *CHReadIncoming(NSURL *source, NSString *suggestedName, NSProgress *progress, NSError **error) {
    if (progress.cancelled) return nil;
    NSDictionary *values = CHLocalFileURL(source)
        ? [source resourceValuesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] error:nil] : nil;
    if (![values[NSURLIsRegularFileKey] boolValue] || [values[NSURLIsSymbolicLinkKey] boolValue]) {
        *error = CHIncomingReadError();
        return nil;
    }

    // Another extension process may be using a recent directory in this container.
    CHCleanIncomingFiles([NSDate dateWithTimeIntervalSinceNow:-24 * 60 * 60]);
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *root = CHIncomingDirectory();
    NSURL *directory = [root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSMutableDictionary *attributes = [@{NSFilePosixPermissions:@0700} mutableCopy];
#if TARGET_OS_IOS
    attributes[NSFileProtectionKey] = NSFileProtectionComplete;
#endif
    if (![files createDirectoryAtURL:root withIntermediateDirectories:YES attributes:attributes error:nil] ||
        ![files createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:attributes error:nil]) {
        *error = CHIncomingProblem(CHIncomingTemporaryStorage,
                                  @"学習用の音声を保存できません。空き容量を確認して再試行してください。");
        return nil;
    }

    CHIncoming *recording = [[CHIncoming alloc] initWithDirectory:directory
                                                    displayName:CHRecordingName(suggestedName, source)];
    if (progress.cancelled) return nil;
    NSError *conversionError = nil;
    if (!CHConvertRecording(source, recording.url, &conversionError)) {
        // System errors nested by the converter can include the file URL.
        *error = conversionError ? [NSError errorWithDomain:conversionError.domain code:conversionError.code
                                                  userInfo:@{NSLocalizedDescriptionKey:conversionError.localizedDescription}]
                                 : CHIncomingReadError();
        return nil;
    }
    return recording;
}

@implementation CHIncoming {
    NSURL *_directory;
}

- (instancetype)initWithDirectory:(NSURL *)directory displayName:(NSString *)displayName {
    self = [super init];
    if (self) {
        _directory = directory;
        _url = [directory URLByAppendingPathComponent:@"recording.wav"];
        _displayName = [displayName copy];
    }
    return self;
}

- (void)dealloc {
    [NSFileManager.defaultManager removeItemAtURL:_directory error:nil];
}

+ (void)cleanStaleFiles {
    CHCleanIncomingFiles(nil);
}

+ (NSProgress *)loadItems:(NSArray<NSExtensionItem *> *)items completion:(CHIncomingCompletion)completion {
    CHIncomingLoad *load = [[CHIncomingLoad alloc] initWithCompletion:completion coordinator:nil];
    NSItemProvider *audioProvider = nil;
    NSString *audioIdentifier = nil;
    BOOL invalid = NO;
    for (NSExtensionItem *item in items) {
        if (![item isKindOfClass:NSExtensionItem.class]) {
            invalid = YES;
            break;
        }
        for (NSItemProvider *provider in item.attachments) {
            NSArray<NSString *> *identifiers = provider.registeredTypeIdentifiers;
            NSString *identifier = CHAudioIdentifier(identifiers);
            if (identifier && !audioProvider) {
                audioProvider = provider;
                audioIdentifier = identifier;
            } else if (identifier || !CHIsAncillaryText(identifiers)) {
                invalid = YES;
                break;
            }
        }
        if (invalid) break;
    }
    if (invalid || !audioProvider) {
        [load finishWithRecording:nil error:CHIncomingProblem(CHIncomingInvalidSelection,
                                                             @"共有する音声ファイルを1件だけ選んでください。")];
        return load.progress;
    }

    NSString *suggestedName = audioProvider.suggestedName;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (load.progress.cancelled) {
            [load finishWithRecording:nil error:nil];
            return;
        }
        NSProgress *provided = [audioProvider loadFileRepresentationForTypeIdentifier:audioIdentifier
                                                                    completionHandler:^(NSURL *url, NSError *error) {
            @autoreleasepool {
                NSError *problem = error ? CHIncomingReadError() : nil;
                // The provider deletes its temporary file when this block returns.
                CHIncoming *recording = problem ? nil : CHReadIncoming(url, suggestedName, load.progress, &problem);
                [load finishWithRecording:recording error:problem];
            }
        }];
        [load trackProviderProgress:provided];
    });
    return load.progress;
}

+ (NSProgress *)loadURL:(NSURL *)url completion:(CHIncomingCompletion)completion {
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    CHIncomingLoad *load = [[CHIncomingLoad alloc] initWithCompletion:completion coordinator:coordinator];
    if (!CHLocalFileURL(url)) {
        [load finishWithRecording:nil error:CHIncomingReadError()];
        return load.progress;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            if (load.progress.cancelled) {
                [load finishWithRecording:nil error:nil];
                return;
            }
            BOOL scoped = [url startAccessingSecurityScopedResource];
            __block NSError *error = nil;
            __block CHIncoming *recording = nil;
            [coordinator coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingWithoutChanges error:nil
                                        byAccessor:^(NSURL *local) {
                recording = CHReadIncoming(local, url.lastPathComponent, load.progress, &error);
            }];
            if (scoped) [url stopAccessingSecurityScopedResource];
            [load finishWithRecording:recording error:recording ? nil : error ?: CHIncomingReadError()];
        }
    });
    return load.progress;
}

@end
