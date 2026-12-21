#import "Home.h"
#import "Incoming.h"
#import "Theme.h"

@interface CHAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UINavigationController *navigation;
@end

@implementation CHAppDelegate
@end

@interface CHSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

// Delete only a copy delivered to this app's own Inbox, never an opened-in-place document.
static void discardInboxCopy(UIOpenURLContext *context) {
    NSURL *url = context.URL;
    if (context.options.openInPlace || !url.isFileURL || url.host.length) return;
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *docs = [files URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *inbox = [docs.URLByResolvingSymlinksInPath URLByAppendingPathComponent:@"Inbox" isDirectory:YES];
    NSURL *parent = url.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath;
    if (![parent.path isEqualToString:inbox.path]) return;
    NSDictionary *attrs = [files attributesOfItemAtPath:url.path error:nil];
    if ([attrs.fileType isEqualToString:NSFileTypeRegular]) [files removeItemAtURL:url error:nil];
}

@implementation CHSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {
    CHAppDelegate *app = (CHAppDelegate *)UIApplication.sharedApplication.delegate;
    if (!app.navigation) app.navigation = [[UINavigationController alloc] initWithRootViewController:[CHHome new]];
    app.navigation.navigationBar.tintColor = CHGreen();
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.tintColor = CHGreen();
    self.window.rootViewController = app.navigation;
    [self.window makeKeyAndVisible];
    if (connectionOptions.URLContexts.count) [self scene:scene openURLContexts:connectionOptions.URLContexts];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    UINavigationController *nav = (UINavigationController *)self.window.rootViewController;
    CHHome *home = (CHHome *)nav.viewControllers.firstObject;
    UIOpenURLContext *item = contexts.anyObject;
    if (contexts.count == 1 && item.URL.isFileURL && [home receiveRecording:^NSProgress *(CHReceived ready) {
        return [CHIncoming loadURL:item.URL completion:^(CHIncoming *recording, NSError *error) {
            discardInboxCopy(item);
            ready(recording, error);
        }];
    }]) return;

    for (UIOpenURLContext *context in contexts) discardInboxCopy(context);
    UIViewController *host = nav;
    while (host.presentedViewController) host = host.presentedViewController;
    CHAlert(host, @"録音を開けませんでした", contexts.count != 1 || !item.URL.isFileURL
        ? @"音声ファイルを1件だけ選んでください。"
        : @"現在の操作を終えてから、もう一度録音を開いてください。");
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    self.window.rootViewController = nil;
    self.window = nil;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(CHAppDelegate.class));
    }
}
