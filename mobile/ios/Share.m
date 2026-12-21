#import "Home.h"
#import "Incoming.h"
#import "Theme.h"

// A Share extension cannot rely on opening its containing app. Run the same
// training, listening and document export views in the host's presentation.
@interface CHShareController : UIViewController
@end

@implementation CHShareController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.modalInPresentation = YES;
    self.preferredContentSize = CGSizeMake(460, 620);
    self.view.backgroundColor = CHBackground();
    self.view.tintColor = CHGreen();

    CHHome *home = [CHHome new];
    __weak CHShareController *weakSelf = self;
    home.finishSharing = ^(BOOL completed) {
        NSExtensionContext *context = weakSelf.extensionContext;
        if (completed) {
            [context completeRequestReturningItems:@[] completionHandler:nil];
        } else {
            [context cancelRequestWithError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]];
        }
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:home];
    [self addChildViewController:nav];
    nav.view.frame = self.view.bounds;
    nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:nav.view];
    [nav didMoveToParentViewController:self];

    NSArray<NSExtensionItem *> *items = self.extensionContext.inputItems;
    [home receiveRecording:^NSProgress *(CHReceived ready) {
        return [CHIncoming loadItems:items completion:ready];
    }];
}
@end
