#import "MTPSongListViewController.h"
#import "MTPSongFinder.h"
#import <objc/message.h>

static NSString *TimeString(NSTimeInterval seconds) {
    long total = (long)floor(seconds);
    if (total >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60];
    return [NSString stringWithFormat:@"%ld:%02ld", total / 60, total % 60];
}

static void Seek(id player, NSTimeInterval time) {
    for (NSString *name in @[@"seekToTime:", @"scrubToTime:"]) {
        SEL selector = NSSelectorFromString(name);
        if (![player respondsToSelector:selector]) continue;
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(player, selector, time);
        return;
    }
    MTPToast(@"MaxTubePlus: couldn't jump to this song");
}

@implementation MTPSongListViewController {
    NSString *_videoID;
    __weak id _player;
    NSArray<MTPSongChapter *> *_located, *_unlocated;
}

+ (void)presentForVideoID:(NSString *)videoID player:(id)player {
    UIViewController *top = MTPTopViewController();
    if (!top || !videoID) return;
    MTPSongListViewController *page = [MTPSongListViewController new];
    page->_videoID = [videoID copy];
    page->_player = player;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
    [top presentViewController:nav animated:YES completion:nil];
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Songs";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:MTPSongsChangedNotification object:nil];
    [self reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)reload {
    NSMutableArray *located = [NSMutableArray array], *unlocated = [NSMutableArray array];
    for (MTPSongChapter *song in [[MTPSongFinder shared] songsForVideoID:_videoID]) [song.located ? located : unlocated addObject:song];
    _located = located;
    _unlocated = unlocated;
    [self.tableView reloadData];
}

- (NSArray<MTPSongChapter *> *)songsInSection:(NSInteger)section { return section == 0 ? _located : _unlocated; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self songsInSection:section].count; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self songsInSection:section].count == 0) return nil;
    return section == 0 ? @"In this video" : @"Exact position unknown";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        for (MTPSongChapter *song in _located) if (song.foundBySound) return @"Songs found by sound show the part that was recognized. The song may start earlier or end later.";
        return nil;
    }
    if (_unlocated.count == 0) return nil;
    NSString *message = [[MTPSongFinder shared] messageForVideoID:_videoID] ?: @"The description gives no time for these songs.";
    for (MTPSongChapter *song in _unlocated) if (song.chapterStart >= 0) return [message stringByAppendingString:@" Tap a song to go to its chapter."];
    return message;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MTPSongChapter *song = [self songsInSection:indexPath.section][indexPath.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = song.title.length ? song.title : (song.link.host ?: @"Unknown song");
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    if (song.located) {
        NSString *range = song.end >= 0 ? [NSString stringWithFormat:@"%@ – %@", TimeString(song.start), TimeString(song.end)] : TimeString(song.start);
        cell.detailTextLabel.text = song.foundBySound ? [range stringByAppendingString:@" · found by sound"] : range;
    } else if (song.chapterStart >= 0) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"In “%@” · %@", song.chapter ?: @"", TimeString(song.chapterStart)];
    }
    if (song.link) {
        UIButton *open = [UIButton buttonWithType:UIButtonTypeSystem];
        [open setImage:[UIImage systemImageNamed:@"arrow.up.right.square"] forState:UIControlStateNormal];
        open.frame = CGRectMake(0, 0, 44, 44);
        open.accessibilityLabel = [@"Open link for " stringByAppendingString:cell.textLabel.text];
        NSURL *link = song.link;
        [open addAction:[UIAction actionWithHandler:^(UIAction *action) {
            [[UIApplication sharedApplication] openURL:link options:@{} completionHandler:nil];
        }] forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = open;
    }
    if (!song.located && song.chapterStart < 0 && !song.link) cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MTPSongChapter *song = [self songsInSection:indexPath.section][indexPath.row];
    if (song.located || song.chapterStart >= 0) {
        Seek(_player, song.located ? song.start : song.chapterStart);
        [self close];
    } else if (song.link) {
        [[UIApplication sharedApplication] openURL:song.link options:@{} completionHandler:nil];
    }
}

@end
