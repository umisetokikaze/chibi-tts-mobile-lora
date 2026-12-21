#import "Paired.h"
#import "Theme.h"
#import "Training.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface CHPaired () <UIDocumentPickerDelegate>
@property(nonatomic, copy) NSArray<NSString *> *sentences;
@property(nonatomic, strong) NSMutableArray<NSURL *> *clips;
@property(nonatomic, copy) void (^selected)(NSArray<NSURL *> *);
@property(nonatomic) NSUInteger editingIndex;
@end

@implementation CHPaired

- (instancetype)initWithClips:(NSArray<NSURL *> *)clips
                     selected:(void (^)(NSArray<NSURL *> *))selected {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.clips = [clips mutableCopy];
        self.sentences = CHPrompts();
        self.selected = selected;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"例文で学習";
    self.tableView.backgroundColor = CHBackground();
    self.tableView.tintColor = CHGreen();
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"学習" style:UIBarButtonItemStyleDone target:self action:@selector(start)];
    [self refresh];
}

- (void)refresh {
    self.navigationItem.rightBarButtonItem.enabled = self.clips.count > 0;
    self.navigationItem.rightBarButtonItem.title = self.clips.count
        ? [NSString stringWithFormat:@"%lu文で学習", (unsigned long)self.clips.count] : @"学習";
    [self.tableView reloadData];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)start {
    NSArray *urls = self.clips.copy;
    void (^selected)(NSArray *) = self.selected;
    [self dismissViewControllerAnimated:YES completion:^{ selected(urls); }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sentences.count - 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @"同じ人が読んだ録音を、1文目から順番に選んでください。1文につき1ファイル、1〜4文で学習できます。";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"例文と録音のタイミングを合わせて音色を学習します。前後の無音を短くしてください。最後の録音は左へスワイプで外せます。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"clip"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"clip"];
    NSUInteger i = indexPath.row;
    BOOL filled = i < self.clips.count;
    BOOL ready = i <= self.clips.count;
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = [NSString stringWithFormat:@"%lu.  %@", (unsigned long)i + 1, self.sentences[i]];
    content.textProperties.numberOfLines = 0;
    content.textProperties.color = ready ? CHInk() : UIColor.secondaryLabelColor;
    content.secondaryText = filled ? self.clips[i].lastPathComponent : (ready ? @"録音を選ぶ" : @"未選択");
    content.secondaryTextProperties.color = ready ? CHGreen() : UIColor.tertiaryLabelColor;
    content.secondaryTextProperties.numberOfLines = 2;
    content.textToSecondaryTextVerticalPadding = 6;
    cell.contentConfiguration = content;
    cell.backgroundColor = CHSurface();
    cell.accessoryType = filled ? UITableViewCellAccessoryCheckmark :
                         (ready ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone);
    cell.userInteractionEnabled = ready;
    cell.accessibilityHint = filled ? @"録音を選び直す" : nil;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row > (NSInteger)self.clips.count) return;
    self.editingIndex = indexPath.row;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeAudio] asCopy:NO];
    picker.delegate = self;
    picker.shouldShowFileExtensions = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
       trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row + 1 != (NSInteger)self.clips.count) return nil;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"外す" handler:^(__unused UIContextualAction *action, __unused UIView *source, void (^done)(BOOL)) {
        [self.clips removeLastObject];
        done(YES);
        [self refresh];
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!urls.count) return;
    NSURL *url = urls.firstObject;
    NSUInteger previous = [self.clips indexOfObject:url];
    if (previous != NSNotFound && previous != self.editingIndex) {
        CHAlert(self, @"選択済みの録音です", @"別の例文を読んだファイルを選んでください。");
        return;
    }
    self.clips[self.editingIndex] = url;
    [self refresh];
}
@end
