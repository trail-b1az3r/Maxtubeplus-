#import "MTPUploadViewController.h"
#import "../Common/MTPCommon.h"
#import <AVFoundation/AVFoundation.h>
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const NSTimeInterval kShortMaxSeconds = 180; // YouTube: square or vertical, up to 3 minutes

typedef NS_ENUM(NSInteger, MTPUploadSlot) { MTPUploadSlotVideo = 0, MTPUploadSlotShort, MTPUploadSlotCount };

@interface MTPUploadItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSURL *file;            // our copy of a video from Files; nil once it is in Photos
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) BOOL landscape;
@end
@implementation MTPUploadItem
- (BOOL)qualifiesAsShort { return !_landscape && _duration > 0 && _duration <= kShortMaxSeconds; }
@end

static NSString *SlotName(MTPUploadSlot slot) { return slot == MTPUploadSlotVideo ? @"Video" : @"Short"; }

static MTPUploadItem *Inspect(NSURL *url, NSString *name) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if (!track) return nil;
    CGSize size = CGSizeApplyAffineTransform(track.naturalSize, track.preferredTransform);
    MTPUploadItem *item = [MTPUploadItem new];
    item.name = name.length ? name : @"Video";
    NSTimeInterval seconds = CMTimeGetSeconds(asset.duration);
    item.duration = isfinite(seconds) ? seconds : 0;
    item.landscape = fabs(size.width) > fabs(size.height);
    return item;
}

#pragma mark - Hand-off to YouTube's uploader

/// Offers the second upload once the user is done with YouTube's screens for
/// the first one. YouTube keeps uploading the first in the background.
@interface MTPUploadHandoff : NSObject
@end

@implementation MTPUploadHandoff {
    NSMutableArray<NSString *> *_steps;
    NSTimer *_timer;
    BOOL _sawUploader;
    NSUInteger _ticks;
}

+ (instancetype)shared {
    static MTPUploadHandoff *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (void)startWithSteps:(NSArray<NSString *> *)steps {
    _steps = [steps mutableCopy];
    [self openNext];
}

- (void)openNext {
    [_timer invalidate];
    _timer = nil;
    NSString *step = _steps.firstObject;
    if (!step) return;
    [_steps removeObjectAtIndex:0];
    MTPToast(MTPOpenYouTubeCreate() ? step : [@"Tap + to continue. " stringByAppendingString:step]);
    if (_steps.count == 0) return;
    _sawUploader = NO;
    _ticks = 0;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

- (void)tick {
    if (++_ticks > 3600) { [_timer invalidate]; _timer = nil; return; }
    UIViewController *top = MTPTopViewController();
    if (!top || [top isBeingDismissed] || [top isBeingPresented]) return;
    if (top.presentingViewController) { _sawUploader = YES; return; }
    if (!_sawUploader) return;
    [_timer invalidate];
    _timer = nil;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ready for the next one?" message:_steps.firstObject preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Not Now" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Continue" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [self openNext]; }]];
    [top presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - Page

@interface MTPUploadViewController () <PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@end

@implementation MTPUploadViewController {
    MTPUploadItem *_items[MTPUploadSlotCount];
    MTPUploadSlot _picking;
    BOOL _busy;
}

+ (void)presentFromTop {
    UIViewController *top = MTPTopViewController();
    if (!top) return;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MTPUploadViewController new]];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:nav animated:YES completion:nil];
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Upload video + Short";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    [self refresh];
}

- (void)dealloc {
    for (NSInteger i = 0; i < MTPUploadSlotCount; i++) if (_items[i].file) [[NSFileManager defaultManager] removeItemAtURL:_items[i].file error:nil];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)refresh {
    if (_busy) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spinner];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Next" style:UIBarButtonItemStyleDone target:self action:@selector(next)];
        self.navigationItem.rightBarButtonItem.enabled = _items[MTPUploadSlotVideo] || _items[MTPUploadSlotShort];
    }
    [self.tableView reloadData];
}

- (void)setBusy:(BOOL)busy { _busy = busy; [self refresh]; }

- (void)showProblem:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Can't use this video" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MTPUploadSlotCount; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _items[section] ? 3 : 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return SlotName(section); }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    MTPUploadItem *item = _items[section];
    if (section == MTPUploadSlotShort) {
        if (item && !item.qualifiesAsShort)
            return item.landscape ? @"This video is wider than it is tall, so YouTube will publish it as a regular video." : @"This video is over 3 minutes, so YouTube will publish it as a regular video.";
        return @"Shorts are square or vertical and up to 3 minutes long.\n\nYouTube's uploader opens once for each. The first keeps uploading while you set up the second.";
    }
    return item.qualifiesAsShort ? @"This video is vertical and under 3 minutes, so YouTube will publish it as a Short." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MTPUploadItem *item = _items[indexPath.section];
    NSInteger row = indexPath.row - (item ? 1 : 0);
    if (row < 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = item.name;
        cell.textLabel.numberOfLines = 0;
        long seconds = lround(item.duration);
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld:%02ld · from %@", seconds / 60, seconds % 60, item.file ? @"Files" : @"Photos"];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.imageView.image = [UIImage systemImageNamed:@"checkmark.circle.fill"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = row == 0 ? @"Choose from Photos" : @"Choose from Files";
    cell.textLabel.textColor = _busy ? [UIColor tertiaryLabelColor] : self.view.tintColor;
    cell.imageView.image = [UIImage systemImageNamed:row == 0 ? @"photo.on.rectangle" : @"folder"];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = indexPath.row - (_items[indexPath.section] ? 1 : 0);
    if (_busy || row < 0) return;
    _picking = indexPath.section;
    if (row == 0) {
        PHPickerConfiguration *config = [PHPickerConfiguration new];
        config.filter = [PHPickerFilter videosFilter];
        PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeMovie] asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    }
}

#pragma mark Picking

- (void)setItem:(MTPUploadItem *)item forSlot:(MTPUploadSlot)slot {
    if (_items[slot].file) [[NSFileManager defaultManager] removeItemAtURL:_items[slot].file error:nil];
    _items[slot] = item;
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    MTPUploadSlot slot = _picking;
    NSString *name = provider.suggestedName;
    self.busy = YES; // iCloud videos are downloaded first
    [provider loadFileRepresentationForTypeIdentifier:UTTypeMovie.identifier completionHandler:^(NSURL *url, NSError *error) {
        // The file only exists during this block; it is already in Photos, so only its details are kept.
        MTPUploadItem *item = url ? Inspect(url, name) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (item) [self setItem:item forSlot:slot];
            self.busy = NO;
            if (!item) [self showProblem:error.localizedDescription ?: @"The video couldn't be read."];
        });
    }];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    MTPUploadSlot slot = _picking;
    self.busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        MTPUploadItem *item = Inspect(url, url.lastPathComponent);
        BOOL compatible = item && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path);
        if (compatible) item.file = url;
        else [[NSFileManager defaultManager] removeItemAtURL:url error:nil]; // our copy, not the original
        dispatch_async(dispatch_get_main_queue(), ^{
            if (compatible) [self setItem:item forSlot:slot];
            self.busy = NO;
            if (!compatible) [self showProblem:@"Photos doesn't support this format, and YouTube's uploader reads from Photos. Convert the video to MP4 or MOV and try again."];
        });
    });
}

#pragma mark Saving and handing over

- (void)next {
    NSMutableArray<MTPUploadItem *> *imports = [NSMutableArray array];
    // YouTube lists the newest video first, so the one uploaded first is saved last.
    for (NSInteger i = MTPUploadSlotCount - 1; i >= 0; i--) if (_items[i].file) [imports addObject:_items[i]];
    if (imports.count == 0) { [self handOver]; return; }

    // Asking without the matching usage text in Info.plist would crash the app.
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    PHAccessLevel level;
    if (info[@"NSPhotoLibraryAddUsageDescription"]) level = PHAccessLevelAddOnly;
    else if (info[@"NSPhotoLibraryUsageDescription"]) level = PHAccessLevelReadWrite;
    else { [self showProblem:@"This YouTube build can't save to Photos. Save the video to Photos from the Files app, then choose it here."]; return; }

    self.busy = YES;
    [PHPhotoLibrary requestAuthorizationForAccessLevel:level handler:^(PHAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) [self import:imports];
            else {
                self.busy = NO;
                [self showProblem:@"YouTube needs permission to add videos to Photos. You can allow it in iOS Settings › YouTube › Photos."];
            }
        });
    }];
}

- (void)import:(NSMutableArray<MTPUploadItem *> *)imports {
    MTPUploadItem *item = imports.firstObject;
    if (!item) { self.busy = NO; [self handOver]; return; }
    [imports removeObjectAtIndex:0];
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
        PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
        request.creationDate = [NSDate date];
        PHAssetResourceCreationOptions *options = [PHAssetResourceCreationOptions new];
        options.originalFilename = item.name;
        [request addResourceWithType:PHAssetResourceTypeVideo fileURL:item.file options:options];
    } completionHandler:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!success) {
                self.busy = NO;
                [self showProblem:[NSString stringWithFormat:@"%@ couldn't be saved to Photos. %@", item.name, error.localizedDescription ?: @""]];
                return;
            }
            [[NSFileManager defaultManager] removeItemAtURL:item.file error:nil];
            item.file = nil;
            [self import:imports];
        });
    }];
}

- (void)handOver {
    if (!self.viewIfLoaded.window) return; // cancelled while saving; the videos stay in Photos
    NSMutableArray *steps = [NSMutableArray array];
    for (NSInteger i = 0; i < MTPUploadSlotCount; i++)
        if (_items[i]) [steps addObject:[NSString stringWithFormat:@"Choose your %@: %@", SlotName(i), _items[i].name]];
    [self dismissViewControllerAnimated:YES completion:^{ [[MTPUploadHandoff shared] startWithSteps:steps]; }];
}

@end
