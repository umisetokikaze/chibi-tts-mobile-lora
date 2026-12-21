#import "Theme.h"

static UIColor *rgb(unsigned int code) {
    return [UIColor colorWithRed:((code >> 16) & 255) / 255.0 green:((code >> 8) & 255) / 255.0
                           blue:(code & 255) / 255.0 alpha:1];
}

static UIColor *pair(unsigned int light, unsigned int dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return rgb(traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light);
    }];
}

UIColor *CHBackground(void) { return pair(0xf6f6ef, 0x101b19); }
UIColor *CHInk(void) { return pair(0x163d35, 0xecf6ef); }
UIColor *CHGreen(void) { return pair(0x006955, 0x91e3c2); }
UIColor *CHTint(void) { return pair(0xe3f2ea, 0x243f38); }
UIColor *CHSurface(void) { return pair(0xffffff, 0x1b2c27); }

UILabel *CHLabel(NSString *text, UIFontTextStyle style, BOOL bold) {
    UILabel *label = [UILabel new];
    label.text = text;
    UIFont *font = [UIFont preferredFontForTextStyle:style];
    if (bold) {
        UIFontDescriptor *d = [font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
        font = [UIFont fontWithDescriptor:d size:0];
        label.accessibilityTraits |= UIAccessibilityTraitHeader;
    }
    label.font = font;
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = bold ? CHInk() : UIColor.secondaryLabelColor;
    label.numberOfLines = 0;
    return label;
}

UIStackView *CHColumn(NSArray<UIView *> *items, CGFloat gap) {
    UIStackView *view = [[UIStackView alloc] initWithArrangedSubviews:items];
    view.axis = UILayoutConstraintAxisVertical;
    view.spacing = gap;
    return view;
}

UIStackView *CHCard(NSArray<UIView *> *items) {
    UIStackView *card = CHColumn(items, 14);
    card.layoutMarginsRelativeArrangement = YES;
    card.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(20, 18, 20, 18);
    card.backgroundColor = CHSurface();
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.cornerRadius = 22;
    return card;
}

UIButton *CHButton(NSString *title, NSString *symbol, BOOL primary, id target, SEL action) {
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.baseBackgroundColor = primary ? CHGreen() : CHTint();
    config.baseForegroundColor = primary ? CHSurface() : CHGreen();
    config.image = [UIImage systemImageNamed:symbol];
    config.imagePadding = 9;
    config.title = title;
    config.titleLineBreakMode = NSLineBreakByWordWrapping;
    config.contentInsets = NSDirectionalEdgeInsetsMake(13, 10, 13, 10);
    config.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    config.background.cornerRadius = 14;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    NSLayoutConstraint *height = [button.heightAnchor constraintGreaterThanOrEqualToConstant:52];
    height.priority = 999;
    height.active = YES;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

void CHAlert(UIViewController *host, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                             preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"閉じる" style:UIAlertActionStyleDefault handler:nil]];
    // An invalid local file may fail before the document picker has finished dismissing.
    id<UIViewControllerTransitionCoordinator> transition =
        host.presentedViewController.transitionCoordinator ?: host.transitionCoordinator;
    if (![transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> c) {
        [host presentViewController:alert animated:YES completion:nil];
    }]) [host presentViewController:alert animated:YES completion:nil];
}
