#import "MTPDescriptionViewController.h"
#import "MTPVideoDetails.h"

@interface MTPDescriptionViewController () <UITextViewDelegate>
@end

@implementation MTPDescriptionViewController {
    NSString *_videoID;
    UITextView *_textView;
    UIActivityIndicatorView *_spinner;
}

+ (void)presentForVideoID:(NSString *)videoID {
    UIViewController *top = MTPTopViewController();
    if (!top || !videoID) return;
    MTPDescriptionViewController *page = [MTPDescriptionViewController new];
    page->_videoID = [videoID copy];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
    [top presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Description";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];

    _textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _textView.backgroundColor = [UIColor clearColor];
    _textView.editable = NO;
    _textView.adjustsFontForContentSizeCategory = YES;
    _textView.alwaysBounceVertical = YES;
    _textView.textContainerInset = UIEdgeInsetsMake(16, 12, 32, 12);
    _textView.delegate = self;
    [self.view addSubview:_textView];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_spinner];
    [NSLayoutConstraint activateConstraints:@[
        [_spinner.centerXAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerXAnchor],
        [_spinner.centerYAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.centerYAnchor],
    ]];
    [self load];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)load {
    self.navigationItem.leftBarButtonItem = nil;
    _textView.attributedText = nil;
    [_spinner startAnimating];
    __weak MTPDescriptionViewController *weakSelf = self;
    [[MTPVideoDetailsProvider shared] detailsForVideoID:_videoID completion:^(MTPVideoDetails *details) { [weakSelf show:details]; }];
}

- (void)show:(MTPVideoDetails *)details {
    [_spinner stopAnimating];
    NSDictionary *body = @{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleBody], NSForegroundColorAttributeName: [UIColor labelColor]};
    NSDictionary *secondary = @{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline], NSForegroundColorAttributeName: [UIColor secondaryLabelColor]};
    if (!details) {
        _textView.attributedText = [[NSAttributedString alloc] initWithString:@"Couldn't load this description. Check your connection and try again." attributes:secondary];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Retry" style:UIBarButtonItemStylePlain target:self action:@selector(load)];
        return;
    }
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    if (details.title) [text appendAttributedString:[[NSAttributedString alloc] initWithString:[details.title stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline], NSForegroundColorAttributeName: [UIColor labelColor]}]];
    if (details.channelName) [text appendAttributedString:[[NSAttributedString alloc] initWithString:[details.channelName stringByAppendingString:@"\n"] attributes:secondary]];
    if (text.length) [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:body]];
    if (details.descriptionText.length) {
        NSMutableAttributedString *description = [details.descriptionText mutableCopy];
        [description addAttributes:body range:NSMakeRange(0, description.length)];
        [text appendAttributedString:description];
    } else {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"This video has no description." attributes:secondary]];
    }
    _textView.attributedText = text;
}

- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)url inRange:(NSRange)range interaction:(UITextItemInteraction)interaction {
    if (interaction != UITextItemInteractionInvokeDefaultAction || ![url.scheme isEqualToString:@"youtube"]) return YES;
    // Links to videos open in YouTube itself, so the sheet has to go first.
    [self dismissViewControllerAnimated:YES completion:^{ [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil]; }];
    return NO;
}

@end
