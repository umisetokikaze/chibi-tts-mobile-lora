#import "Preview.h"
#import "Theme.h"
#import <AVFoundation/AVFoundation.h>
#include <math.h>

@interface CHWave : UIView
@property(nonatomic, copy) NSData *samples;
@property(nonatomic) double fraction;
@end

@implementation CHWave
- (void)drawRect:(CGRect)rect {
    if (self.samples.length <= 44) return;
    // The preview writer emits a 44-byte header followed by mono PCM16.
    NSUInteger count = (self.samples.length - 44) / sizeof(int16_t);
    const int16_t *pcm = (const int16_t *)((const unsigned char *)self.samples.bytes + 44);
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    NSUInteger bars = MAX(1, floor(width / 5));
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(ctx, 2.6);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    UIColor *played = CHGreen(), *remaining = [played colorWithAlphaComponent:.42];
    for (NSUInteger i = 0; i < bars; ++i) {
        int peak = 0;
        for (NSUInteger j = count * i / bars; j < count * (i + 1) / bars; ++j)
            peak = MAX(peak, abs(pcm[j]));
        CGFloat radius = 0.6 + (height - 4) * .5 * sqrt(peak / 32768.0);
        CGFloat x = (i + .5) * width / bars;
        [(x < width * self.fraction ? played : remaining) setStroke];
        CGContextMoveToPoint(ctx, x, height / 2 - radius);
        CGContextAddLineToPoint(ctx, x, height / 2 + radius);
        CGContextStrokePath(ctx);
    }
}
@end

@interface CHPreview ()
@property(nonatomic, strong) CHWave *wave;
@property(nonatomic, strong) UILabel *duration;
@property(nonatomic, strong) UIImageView *icon;
@property(nonatomic, readwrite, strong) NSURL *url;
@end

@implementation CHPreview
- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = CHTint();
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.cornerRadius = 15;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.circle.fill"]];
    self.icon.tintColor = CHGreen();
    self.icon.contentMode = UIViewContentModeScaleAspectFit;
    self.duration = CHLabel(@"", UIFontTextStyleCaption1, NO);
    self.wave = [CHWave new];
    self.wave.contentMode = UIViewContentModeRedraw;
    self.wave.opaque = NO;
    self.wave.backgroundColor = UIColor.clearColor;
    UIStackView *caption = CHColumn(@[CHLabel(title, UIFontTextStyleSubheadline, YES), self.duration], 2);
    [caption setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[self.icon, caption, self.wave]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    row.userInteractionEnabled = NO;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:13],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-13],
        [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:13],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-13],
        [self.icon.widthAnchor constraintEqualToConstant:32],
        [self.icon.heightAnchor constraintEqualToConstant:32],
        [self.wave.heightAnchor constraintEqualToConstant:38],
        [self.wave.widthAnchor constraintGreaterThanOrEqualToConstant:20]
    ]];
    return self;
}

- (void)loadWave:(NSURL *)url {
    self.url = url;
    self.wave.samples = url ? [NSData dataWithContentsOfURL:url] : nil;
    self.enabled = self.wave.samples.length > 44;
    self.duration.text = self.enabled ?
        [NSString stringWithFormat:@"%.1f 秒", (self.wave.samples.length - 44) / 48000.0] : @"";
    self.accessibilityValue = self.duration.text;
    self.fraction = 0;
}

- (void)setFraction:(double)value {
    self.wave.fraction = value;
    [self.wave setNeedsDisplay];
}

- (double)fraction { return self.wave.fraction; }

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? .68 : 1;
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    self.icon.image = [UIImage systemImageNamed:selected ? @"stop.circle.fill" : @"play.circle.fill"];
    self.accessibilityValue = selected ? @"再生中" : self.duration.text;
}
@end

@interface CHPlayback () <AVAudioPlayerDelegate>
@property(nonatomic, weak) UIViewController *host;
@property(nonatomic, strong) AVAudioPlayer *player;
@property(nonatomic, strong) CHPreview *playing;
@property(nonatomic, strong) NSTimer *timer;
@end

@implementation CHPlayback
- (instancetype)initWithHost:(UIViewController *)host {
    self = [super init];
    if (!self) return nil;
    _host = host;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
#ifdef CH_SHARE_EXTENSION
    [center addObserver:self selector:@selector(interrupted:) name:NSExtensionHostDidEnterBackgroundNotification object:nil];
#else
    [center addObserver:self selector:@selector(interrupted:) name:UIApplicationDidEnterBackgroundNotification object:nil];
#endif
    [center addObserver:self selector:@selector(routeChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [self stopPlayback];
}

- (void)play:(CHPreview *)clip {
    BOOL stop = clip == self.playing;
    [self stopPlayback];
    if (stop) return;
    NSError *error = nil;
    AVAudioSession *session = AVAudioSession.sharedInstance;
    self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:clip.url error:&error];
    self.player.delegate = self;
    if (!self.player || ![session setCategory:AVAudioSessionCategoryPlayback error:&error] ||
        ![session setActive:YES error:&error] || ![self.player play]) {
        [self stopPlayback];
        CHAlert(self.host, @"再生できませんでした", error.localizedDescription ?: @"出力先をご確認ください。");
        return;
    }
    self.playing = clip;
    clip.selected = YES;
    __weak CHPlayback *weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 24 repeats:YES block:^(__unused NSTimer *timer) {
        CHPlayback *playback = weakSelf;
        AVAudioPlayer *player = playback.player;
        if (player.duration > 0) playback.playing.fraction = player.currentTime / player.duration;
    }];
}

- (void)stopPlayback {
    [self.timer invalidate];
    self.timer = nil;
    self.playing.selected = NO;
    self.playing.fraction = 0;
    self.playing = nil;
    if (!self.player) return;
    [self.player stop];
    self.player = nil;
    [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (player == self.player) [self stopPlayback];
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if (player == self.player) {
        [self stopPlayback];
        CHAlert(self.host, @"再生できませんでした", error.localizedDescription);
    }
}

- (void)interrupted:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{ [self stopPlayback]; });
}

- (void)routeChanged:(NSNotification *)note {
    if ([note.userInfo[AVAudioSessionRouteChangeReasonKey] integerValue] == AVAudioSessionRouteChangeReasonOldDeviceUnavailable)
        [self interrupted:note];
}
@end
