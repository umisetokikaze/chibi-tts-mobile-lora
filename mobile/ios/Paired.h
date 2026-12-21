#import <UIKit/UIKit.h>

@interface CHPaired : UITableViewController
- (instancetype)initWithClips:(NSArray<NSURL *> *)clips
                     selected:(void (^)(NSArray<NSURL *> *))selected;
@end
