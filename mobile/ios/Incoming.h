#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CHIncoming : NSObject
// Keep the recording alive while using its private, normalized WAV file.
@property(nonatomic, readonly) NSURL *url;
@property(nonatomic, readonly) NSString *displayName;

// Completion is asynchronous on the main queue. Cancellation returns nil, nil.
+ (NSProgress *)loadItems:(NSArray<NSExtensionItem *> *)items
               completion:(void (^)(CHIncoming * _Nullable recording, NSError * _Nullable error))completion;
+ (NSProgress *)loadURL:(NSURL *)url
             completion:(void (^)(CHIncoming * _Nullable recording, NSError * _Nullable error))completion;
// Call only at app startup, before accepting recordings.
+ (void)cleanStaleFiles;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
