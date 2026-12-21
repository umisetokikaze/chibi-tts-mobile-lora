#import <UIKit/UIKit.h>

@interface CHPreview : UIControl
- (instancetype)initWithTitle:(NSString *)title;
- (void)loadWave:(NSURL *)url;
@property(nonatomic, readonly) NSURL *url;
@property(nonatomic) double fraction;
@end

@interface CHPlayback : NSObject
- (instancetype)initWithHost:(UIViewController *)host;
- (void)play:(CHPreview *)clip;
- (void)stopPlayback;
@end
