#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class CHIncoming;

@interface CHResult : NSObject
@property(nonatomic, readonly) NSURL *folder;
@property(nonatomic, readonly) NSString *voice;
@property(nonatomic, readonly) NSTimeInterval seconds;

+ (nullable instancetype)latest;
- (BOOL)erase:(NSError **)error;
@end

typedef void (^CHStep)(NSInteger stage, float fraction);
typedef void (^CHDone)(CHResult * _Nullable result, NSError * _Nullable error);

FOUNDATION_EXPORT NSArray<NSString *> *CHPrompts(void);
FOUNDATION_EXPORT NSProgress *CHTrain(NSArray<NSURL *> *sources, BOOL paired, NSInteger selectedVoice,
                                     CHStep step, CHDone done);
FOUNDATION_EXPORT NSProgress *CHTrainIncoming(CHIncoming *recording, NSInteger selectedVoice, CHStep step, CHDone done);

NS_ASSUME_NONNULL_END
