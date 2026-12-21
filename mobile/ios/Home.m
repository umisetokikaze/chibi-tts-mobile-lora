#import "Home.h"
#import "Preview.h"
#import "Incoming.h"
#ifndef CH_SHARE_EXTENSION
#import "Paired.h"
#endif
#import "Theme.h"
#import "Training.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface CHHome () <UIDocumentPickerDelegate>
@property(nonatomic, strong) UIScrollView *scroll;
@property(nonatomic, strong) UIStackView *column, *working, *output;
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic, strong) UISegmentedControl *choice;
@property(nonatomic, strong) UILabel *stage, *summary, *saved;
@property(nonatomic, strong) UIProgressView *progress;
@property(nonatomic, strong) UIButton *cancel;
@property(nonatomic, strong) CHPreview *before, *after;
@property(nonatomic, strong) CHPlayback *playback;
@property(nonatomic, strong) NSProgress *job;
@property(nonatomic, strong) CHResult *result;
@property(nonatomic, strong) CHIncoming *incoming;
@property(nonatomic) BOOL didExport;
@property(nonatomic, weak) UIDocumentPickerViewController *importer;
@property(nonatomic, copy) NSString *exportName;
@property(nonatomic, copy) NSArray<NSURL *> *pendingClips;
@property(nonatomic) BOOL previousIdleSetting;
@end

@implementation CHHome

- (void)dealloc {
    [_job cancel];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = CHBackground();
    self.view.tintColor = CHGreen();
    self.navigationItem.title = @"ちび音声ラボ";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"info.circle"] style:UIBarButtonItemStylePlain
        target:self action:@selector(info)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"録音の扱いとモデル情報";

    self.pendingClips = @[];
#ifndef CH_SHARE_EXTENSION
    [CHIncoming cleanStaleFiles];
#endif
    if (self.finishSharing) {
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
            initWithTitle:@"キャンセル" style:UIBarButtonItemStylePlain target:self action:@selector(closeShare)];
    }
    self.choice = [[UISegmentedControl alloc] initWithItems:@[@"自動", @"yamato", @"mio"]];
    self.choice.selectedSegmentIndex = 0;
    self.choice.accessibilityLabel = @"ベースの声";
    [self.choice.heightAnchor constraintGreaterThanOrEqualToConstant:38].active = YES;
    self.choice.accessibilityIdentifier = @"base";
    self.playback = [[CHPlayback alloc] initWithHost:self];
    self.working = [self makeProgress];
    self.output = [self makeOutput];
    UILabel *footer = CHLabel(@"chibi-tts-small   /   v0.1.0", UIFontTextStyleCaption1, NO);
    footer.textAlignment = NSTextAlignmentCenter;
    UIStackView *column = CHColumn(@[footer], 24);
    self.column = column;
    column.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll = [UIScrollView new];
    self.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.view addSubview:self.scroll];
    [self.scroll addSubview:column];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *content = self.scroll.contentLayoutGuide;
    UILayoutGuide *frame = self.scroll.frameLayoutGuide;
    NSLayoutConstraint *fill = [column.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-36];
    fill.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [self.scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
        [column.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [column.widthAnchor constraintLessThanOrEqualToConstant:550], fill,
        [column.widthAnchor constraintLessThanOrEqualToAnchor:frame.widthAnchor constant:-36],
        [column.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
        [column.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-28]
    ]];
    self.result = [CHResult latest];
    if (self.result) [self showResult];
    else if (!self.finishSharing) [self showInput];
}

- (UIStackView *)makeInput {
    BOOL received = self.incoming != nil;
    UILabel *kicker = CHLabel(received ? @"共有された録音" : @"SPEAKER  LoRA", UIFontTextStyleCaption1, YES);
    UIColor *white = UIColor.whiteColor;
    kicker.textColor = [white colorWithAlphaComponent:.82];
    UILabel *title = CHLabel(received ? self.incoming.displayName : @"声を学習する",
                             received ? UIFontTextStyleTitle2 : UIFontTextStyleLargeTitle, YES);
    title.numberOfLines = 2;
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    title.textColor = white;
    UILabel *instructions = CHLabel(received ? @"使用許可のある一人分の録音で学習してください。"
        : @"静かな場所で一人が話した、10〜30秒の録音がおすすめです。内容は自由です。", UIFontTextStyleBody, NO);
    instructions.textColor = [white colorWithAlphaComponent:.94];
    UIImageView *symbol = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"waveform"]];
    symbol.contentMode = UIViewContentModeScaleAspectFit;
    symbol.tintColor = [UIColor colorWithRed:.81 green:1 blue:.68 alpha:1];
    [symbol.heightAnchor constraintEqualToConstant:32].active = YES;
    [symbol.widthAnchor constraintEqualToConstant:36].active = YES;
    UIStackView *brand = [[UIStackView alloc] initWithArrangedSubviews:@[kicker, symbol]];
    brand.alignment = UIStackViewAlignmentCenter;
    UIStackView *hero = CHCard(@[brand, title, instructions]);
    hero.spacing = 8;
    hero.backgroundColor = [UIColor colorWithRed:.01 green:.34 blue:.28 alpha:1];

    NSMutableArray<UIView *> *content = [@[
        CHLabel(@"ベースの声", UIFontTextStyleHeadline, YES), self.choice,
        CHLabel(@"自動では録音の声の高さに合わせて選びます。", UIFontTextStyleFootnote, NO)
    ] mutableCopy];
    if (self.result) {
        [content addObject:CHLabel(@"学習が完了すると前回の結果が置き換わります。必要なファイルは先に保存してください。",
                                   UIFontTextStyleFootnote, NO)];
    }
    if (received) {
        UIButton *start = CHButton(@"この録音で学習", @"waveform", YES, self, @selector(trainShared));
        start.accessibilityIdentifier = @"trainShared";
        [content addObject:start];
    }
#ifndef CH_SHARE_EXTENSION
    else {
        UIButton *choose = CHButton(@"録音を選んで学習", @"folder", YES, self, @selector(pick));
        choose.accessibilityIdentifier = @"import";
        [content addObjectsFromArray:@[choose, CHButton(@"例文で学習", @"text.book.closed", NO, self, @selector(pairClips)),
            CHLabel(@"WAV・M4A など、最大60秒。使用許可のある録音を選んでください。", UIFontTextStyleFootnote, NO)]];
    }
    if (self.result || received) {
        [content addObject:CHButton(self.result ? @"前回の結果に戻る" : @"録音を外す",
                                    @"arrow.uturn.left", NO, self, @selector(discardIncoming))];
    }
#endif
    NSMutableArray *items = [@[hero, CHCard(content)] mutableCopy];
    if (!received) {
        [items addObject:CHLabel(@"「ボイスメモ」や「ファイル」で録音を共有し、「ちび音声ラボ」を選んでも学習できます。",
                                 UIFontTextStyleSubheadline, NO)];
    }
    [items addObject:CHLabel(self.finishSharing
        ? @"学習は端末内で完結します。必要な結果は共有画面を閉じる前に保存してください。"
        : @"学習は端末内で完結します。アプリには直近の学習結果だけが残ります。", UIFontTextStyleFootnote, NO)];
    return CHColumn(items, 16);
}

- (UIStackView *)makeProgress {
    self.progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progress.progressTintColor = CHGreen();
    self.stage = CHLabel(@"", UIFontTextStyleHeadline, YES);
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    spinner.color = CHGreen();
    self.spinner = spinner;
    self.cancel = CHButton(@"中止", @"stop.fill", NO, self, @selector(cancelJob));
    return CHCard(@[spinner, self.stage, self.progress,
        CHLabel(@"完了までこの画面を開いておいてください。", UIFontTextStyleSubheadline, NO), self.cancel]);
}

- (UIStackView *)makeOutput {
    self.summary = CHLabel(@"", UIFontTextStyleSubheadline, NO);
    self.before = [[CHPreview alloc] initWithTitle:@"学習前"];
    self.after = [[CHPreview alloc] initWithTitle:@"学習後"];
    for (CHPreview *clip in @[self.before, self.after]) {
        [clip addTarget:self.playback action:@selector(play:) forControlEvents:UIControlEventTouchUpInside];
    }
    self.after.accessibilityIdentifier = @"after";
    UIStackView *listen = CHCard(@[
        CHLabel(@"声を聴き比べる", UIFontTextStyleTitle2, YES), self.summary,
        CHLabel([NSString stringWithFormat:@"「%@」", CHPrompts().lastObject], UIFontTextStyleBody, NO),
        self.before, self.after
    ]);
    self.saved = CHLabel(@"", UIFontTextStyleFootnote, NO);
    self.saved.textColor = CHGreen();
    UIButton *lora = CHButton(@"LoRA を保存", @"square.and.arrow.down", YES, self, @selector(saveAdapter));
    UIButton *zip = CHButton(@"統合モデルを保存", @"archivebox", NO, self, @selector(saveModel));
    lora.accessibilityIdentifier = @"adapter";
    zip.accessibilityIdentifier = @"checkpoint";
    UIStackView *exports = CHCard(@[lora, zip, self.saved,
        CHLabel(@"LoRA は約10 KBの差分です。統合モデルは約18 MBの ZIP で、展開すると chibi-tts で使えます。",
                UIFontTextStyleFootnote, NO)]);
    if (self.finishSharing) {
        UILabel *note = CHLabel(@"この画面を閉じると、保存していない結果は消えます。", UIFontTextStyleFootnote, YES);
        return CHColumn(@[listen, exports, note], 16);
    }
    UIButton *erase = [UIButton buttonWithType:UIButtonTypeSystem];
    [erase setTitle:@"アプリ内の学習結果を削除" forState:UIControlStateNormal];
    erase.tintColor = UIColor.systemRedColor;
    [erase.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [erase addTarget:self action:@selector(confirmErase) forControlEvents:UIControlEventTouchUpInside];
    return CHColumn(@[listen, exports, CHButton(@"別の録音を学習", @"plus", NO, self, @selector(showInput)), erase], 16);
}

- (void)display:(UIView *)active {
    [self.playback stopPlayback];
    [self.panel removeFromSuperview];
    self.panel = active;
    [self.column insertArrangedSubview:active atIndex:0];
    if (active == self.working) [self.spinner startAnimating];
    else [self.spinner stopAnimating];
    [self.scroll setContentOffset:CGPointZero animated:NO];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, nil);
}

- (void)showInput {
    [self display:[self makeInput]];
}

- (void)discardIncoming {
    self.incoming = nil;
    if (self.result) [self showResult];
    else [self showInput];
}

- (void)showResult {
    if (!self.result) return;
    self.saved.hidden = YES;
    self.summary.text = [NSString stringWithFormat:@"ベース  %@   /   学習と試聴準備  %.1f 秒",
                         self.result.voice, self.result.seconds];
    [self.before loadWave:[self.result.folder URLByAppendingPathComponent:@"before.wav"]];
    [self.after loadWave:[self.result.folder URLByAppendingPathComponent:@"after.wav"]];
    [self display:self.output];
}

- (void)info {
    NSString *retention = self.finishSharing
        ? @"共有画面で作った結果はアプリ本体に残りません。必要なものは閉じる前に保存してください。"
        : @"直近の結果は端末内に保持します。";
    CHAlert(self, @"ちび音声ラボ", [NSString stringWithFormat:
        @"話す速さや間はベースのまま、声の高さと音色を調整します。\n\n録音は端末内で処理します。%@保存先にクラウドを選ぶと、そのサービスにファイルが渡ります。\n\nchibi-tts-small v0.1.0\nsimulacra-inc / Apache License 2.0\n非公式 iOS 版", retention]);
}

- (void)setBusy:(BOOL)working {
    self.navigationItem.leftBarButtonItem.enabled = !working;
    self.navigationItem.rightBarButtonItem.enabled = !working;
    if (!working) return;
    self.cancel.enabled = YES;
    self.stage.text = @"録音を読み込み中";
    self.progress.progress = 0;
    [self display:self.working];
}

- (BOOL)receiveRecording:(CHLoadRecording)load {
    [self loadViewIfNeeded];
    if (self.job || self.incoming || self.presentedViewController) return NO;
    [self setBusy:YES];
    __weak CHHome *weakSelf = self;
    self.job = load(^(CHIncoming *recording, NSError *error) {
        CHHome *home = weakSelf;
        if (!home) return;
        BOOL cancelled = home.job.cancelled;
        home.job = nil;
        [home setBusy:NO];
        if (recording && !cancelled) {
            home.incoming = recording;
            [home showInput];
        } else if (home.finishSharing) {
            if (cancelled) {
                [home endShare];
                return;
            }
            [home display:CHCard(@[CHLabel(@"録音を開けませんでした", UIFontTextStyleHeadline, YES),
                CHLabel(error.localizedDescription ?: @"音声を1件だけ共有してください。", UIFontTextStyleBody, NO),
                CHButton(@"閉じる", @"xmark", NO, home, @selector(closeShare))])];
        } else {
            [home discardIncoming];
            if (error && !cancelled) CHAlert(home, @"録音を開けませんでした", error.localizedDescription);
        }
    });
    return YES;
}

- (void)trainShared {
    if (self.incoming) [self beginTraining:@[] paired:NO];
}

- (void)endShare {
    if (!self.finishSharing) return;
    [self.playback stopPlayback];
    self.incoming = nil;
    self.result = nil;
    void (^finish)(BOOL) = self.finishSharing;
    self.finishSharing = nil;
    finish(self.didExport);
}

- (void)closeShare {
    if (self.job || self.presentedViewController) return;
    [self.playback stopPlayback];
    if (!self.result || self.didExport) {
        [self endShare];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存せずに閉じますか？"
        message:@"この学習結果はアプリ本体には残りません。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"戻る" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"閉じる" style:UIAlertActionStyleDestructive
        handler:^(__unused UIAlertAction *action) { [self endShare]; }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#ifndef CH_SHARE_EXTENSION
- (void)pairClips {
    if (self.job || self.presentedViewController) return;
    CHPaired *screen = [[CHPaired alloc] initWithClips:self.pendingClips selected:^(NSArray<NSURL *> *urls) {
        self.pendingClips = urls;
        [self beginTraining:urls paired:YES];
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:screen];
    nav.navigationBar.tintColor = CHGreen();
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)pick {
    if (self.job || self.presentedViewController) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeAudio] asCopy:NO];
    picker.delegate = self;
    picker.shouldShowFileExtensions = YES;
    self.importer = picker;
    [self presentViewController:picker animated:YES completion:nil];
}

#endif

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    if (controller != self.importer) {
        self.didExport = YES;
        self.navigationItem.leftBarButtonItem.title = @"完了";
        self.saved.hidden = NO;
        self.saved.text = [NSString stringWithFormat:@"%@ を保存しました。", self.exportName];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.saved.text);
        return;
    }
    [self beginTraining:urls paired:NO];
}

- (void)beginTraining:(NSArray<NSURL *> *)urls paired:(BOOL)paired {
    if (self.job) return;
#ifndef CH_SHARE_EXTENSION
    self.previousIdleSetting = UIApplication.sharedApplication.idleTimerDisabled;
    UIApplication.sharedApplication.idleTimerDisabled = YES;
#endif
    [self setBusy:YES];
    NSInteger voice = self.choice.selectedSegmentIndex - 1;
    CHStep progress = ^(NSInteger phase, float fraction) {
        if (self.job.cancelled) return;
        NSArray *steps = @[@"録音を読み込み中", @"モデルを読み込み中", @"声の高さと音色を学習中",
                            @"試聴用の音声を生成中", @"ファイルを準備中"];
        self.stage.text = steps[phase];
        self.job.completedUnitCount = lround(fraction * self.job.totalUnitCount);
        [self.progress setProgress:fraction animated:YES];
    };
    CHDone done = ^(CHResult *result, NSError *error) {
        self.job = nil;
#ifndef CH_SHARE_EXTENSION
        UIApplication.sharedApplication.idleTimerDisabled = self.previousIdleSetting;
#endif
        [self setBusy:NO];
        if (result) {
            self.pendingClips = @[];
            self.incoming = nil;
            self.result = result;
            self.didExport = NO;
            self.navigationItem.leftBarButtonItem.title = @"閉じる";
            [self showResult];
        } else {
            [self showInput];
            if (error) CHAlert(self, @"学習できませんでした", error.localizedDescription);
        }
    };
    self.job = self.incoming ? CHTrainIncoming(self.incoming, voice, progress, done)
                             : CHTrain(urls, paired, voice, progress, done);
}

- (void)cancelJob {
    [self.job cancel];
    self.stage.text = @"現在の処理が終わり次第、中止します";
    self.cancel.enabled = NO;
}

- (void)exportFile:(NSString *)name {
    [self.playback stopPlayback];
    NSURL *url = [self.result.folder URLByAppendingPathComponent:name];
    if (![url checkResourceIsReachableAndReturnError:nil]) {
        CHAlert(self, @"保存できませんでした", @"ファイルを読み込めません。もう一度学習してください。");
        return;
    }
    self.exportName = name;
    self.saved.hidden = YES;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForExportingURLs:@[url] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)saveAdapter { [self exportFile:@"voice.safetensors"]; }
- (void)saveModel { [self exportFile:@"chibi-voice.zip"]; }

- (void)confirmErase {
    [self.playback stopPlayback];
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"学習結果を削除しますか？"
        message:@"「ファイル」に保存済みのものは残ります。" preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"削除" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        NSError *error = nil;
        if (![self.result erase:&error]) {
            CHAlert(self, @"削除できませんでした", error.localizedDescription);
            return;
        }
        self.pendingClips = @[];
        self.result = nil;
        [self.before loadWave:nil];
        [self.after loadWave:nil];
        [self showInput];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

@end
