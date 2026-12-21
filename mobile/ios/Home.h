#import <UIKit/UIKit.h>

@class CHIncoming;
typedef void (^CHReceived)(CHIncoming *recording, NSError *error);
typedef NSProgress * (^CHLoadRecording)(CHReceived completion);

@interface CHHome : UIViewController
@property(nonatomic, copy) void (^finishSharing)(BOOL completed);
- (BOOL)receiveRecording:(CHLoadRecording)load;
@end
