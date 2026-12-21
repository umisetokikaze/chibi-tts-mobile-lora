#import <UIKit/UIKit.h>

UIColor *CHBackground(void);
UIColor *CHInk(void);
UIColor *CHGreen(void);
UIColor *CHTint(void);
UIColor *CHSurface(void);
UILabel *CHLabel(NSString *text, UIFontTextStyle style, BOOL bold);
UIStackView *CHColumn(NSArray<UIView *> *items, CGFloat gap);
UIStackView *CHCard(NSArray<UIView *> *items);
UIButton *CHButton(NSString *title, NSString *symbol, BOOL primary, id target, SEL action);
void CHAlert(UIViewController *host, NSString *title, NSString *message);
