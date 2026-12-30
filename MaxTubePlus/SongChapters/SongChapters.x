// Song chapters: a "Songs" button next to YouTube's Chapters button and purple
// markers on the scrub bar.
//
// Hook points (same ones YTVideoOverlay and iSponsorBlock use):
//  * YTInlinePlayerBarContainerView: layout and show/hide of the bottom row.
//  * YTModularPlayerBarView / YTSegmentableInlinePlayerBarView: layout of the
//    bar itself, where the markers are drawn.
// Every selector is checked before it is hooked.

#import <objc/runtime.h>
#import <objc/message.h>
#import "MTPSongFinder.h"
#import "MTPSongListViewController.h"
#import "../Common/MTPContext.h"

static const void *kButtonKey = &kButtonKey;
static const void *kMarkersKey = &kMarkersKey;
static const void *kRowHiddenKey = &kRowHiddenKey;
static NSHashTable<UIView *> *gViews; // containers and bars to refresh when songs change

static id Send0(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return (target && [target respondsToSelector:sel]) ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

static BOOL SendBool(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return target && [target respondsToSelector:sel] && ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
}

static id PlayerForView(UIView *view) {
    Class playerClass = NSClassFromString(@"YTPlayerViewController");
    for (UIResponder *r = view; r; r = r.nextResponder) if (playerClass && [r isKindOfClass:playerClass]) return r;
    return nil;
}

static NSString *VideoID(id player) {
    NSString *videoID = Send0(player, @"contentVideoID") ?: Send0(player, @"currentVideoID");
    return [videoID isKindOfClass:[NSString class]] ? videoID : nil;
}

static NSTimeInterval VideoDuration(id player) {
    SEL sel = NSSelectorFromString(@"currentVideoTotalMediaTime");
    CGFloat total = [player respondsToSelector:sel] ? ((CGFloat (*)(id, SEL))objc_msgSend)(player, sel) : 0;
    return isfinite(total) && total > 0 ? total : 0;
}

/// Songs to show for a player; starts the search when needed. During ads the
/// bar belongs to the ad, so nothing is shown.
static NSArray<MTPSongChapter *> *SongsForPlayer(id player) {
    NSTimeInterval duration = VideoDuration(player);
    if (!player || duration <= 0 || SendBool(player, @"isPlayingAd")) return @[];
    NSString *videoID = VideoID(player);
    [[MTPSongFinder shared] findSongsForVideoID:videoID player:player duration:duration];
    return [[MTPSongFinder shared] songsForVideoID:videoID];
}

// ---------------------------------------------------------------------------
// Scrub bar markers
// ---------------------------------------------------------------------------

@interface MTPSongMarkersView : UIView
@property (nonatomic, copy) NSArray<MTPSongChapter *> *songs;
@property (nonatomic) NSTimeInterval duration;
@end

@implementation MTPSongMarkersView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}
- (void)drawRect:(CGRect)rect {
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    // Light purple: apart from YouTube's red/white and SponsorBlock's colors.
    [[UIColor colorWithRed:0.72 green:0.53 blue:1 alpha:1] setFill];
    for (MTPSongChapter *song in _songs) {
        if (!song.located || song.start >= _duration) continue;
        NSTimeInterval end = song.end > song.start ? MIN(song.end, _duration) : _duration;
        CGFloat x = song.start / _duration * width;
        // A 1.5 pt gap separates songs that follow each other.
        CGFloat w = MAX((end - song.start) / _duration * width - 1.5, 2);
        UIRectFill(CGRectMake(x, 0, w, height));
    }
}
@end

static UIView *DirectChild(UIView *parent, UIView *descendant) {
    while (descendant && descendant.superview != parent) descendant = descendant.superview;
    return descendant;
}

static void UpdateMarkers(UIView *bar) {
    [gViews addObject:bar];
    MTPSongMarkersView *markers = objc_getAssociatedObject(bar, kMarkersKey);
    id player = PlayerForView(bar);
    NSArray *songs = SendBool(bar, @"isVideoModeLive") ? @[] : SongsForPlayer(player);
    BOOL any = NO;
    for (MTPSongChapter *song in songs) if (song.located) { any = YES; break; }

    UIView *track = nil, *scrubber = nil;
    if (any) {
        for (UIView *view in bar.subviews) {
            NSString *name = NSStringFromClass([view class]);
            if ([name containsString:@"Scrubber"]) scrubber = view;
            else if (!track && ([name containsString:@"RectangleDecoration"] || [name containsString:@"ProgressDecoration"] || [name containsString:@"SegmentView"])) track = view;
        }
        if (!track) {
            @try { track = DirectChild(bar, [[bar valueForKey:@"_segmentViews"] firstObject]); } @catch (__unused NSException *e) {}
        }
        if (!scrubber) {
            @try { scrubber = DirectChild(bar, [bar valueForKey:@"_scrubberCircle"]); } @catch (__unused NSException *e) {}
        }
    }
    // YouTube 21.47 publishes the exact frame of its track; older bars don't.
    CGRect trackFrame = track ? track.frame : CGRectZero;
    SEL barFrameSel = NSSelectorFromString(@"barFrame");
    if (any && [bar respondsToSelector:barFrameSel]) {
        NSMethodSignature *signature = [bar methodSignatureForSelector:barFrameSel];
        if (strcmp(signature.methodReturnType, @encode(CGRect)) == 0) {
            NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];
            call.selector = barFrameSel;
            [call invokeWithTarget:bar];
            CGRect frame = CGRectZero;
            [call getReturnValue:&frame];
            if (frame.size.width > 0 && frame.size.height > 0) trackFrame = frame;
        }
    }
    if (!any || trackFrame.size.height <= 0 || bar.bounds.size.width <= 0) { markers.hidden = YES; return; }
    if (!markers) {
        markers = [[MTPSongMarkersView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(bar, kMarkersKey, markers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:markers];
    }
    // The lower half of the track, so playback progress stays visible above it.
    CGFloat height = MIN(MAX(trackFrame.size.height / 2, 2), trackFrame.size.height);
    CGRect frame = CGRectMake(0, CGRectGetMaxY(trackFrame) - height, bar.bounds.size.width, height);
    if (!CGRectEqualToRect(markers.frame, frame)) markers.frame = frame;
    // Reordering triggers another layout pass, so only do it when it is wrong.
    NSUInteger index = [bar.subviews indexOfObjectIdenticalTo:markers];
    if (scrubber) {
        if (index + 1 >= bar.subviews.count || bar.subviews[index + 1] != scrubber) [bar insertSubview:markers belowSubview:scrubber];
    } else if (bar.subviews.lastObject != markers) {
        [bar bringSubviewToFront:markers];
    }
    markers.hidden = NO;
    NSTimeInterval duration = VideoDuration(player);
    if (markers.duration != duration || ![markers.songs isEqualToArray:songs]) {
        markers.duration = duration;
        markers.songs = songs;
        [markers setNeedsDisplay];
    }
}

// ---------------------------------------------------------------------------
// Songs button
// ---------------------------------------------------------------------------

static BOOL Visible(UIView *view) { return view && !view.hidden && view.window && view.bounds.size.width > 0; }

static UIView *FindChapterView(UIView *root, UIView *excluded, int depth) {
    if (depth > 6) return nil;
    for (UIView *view in root.subviews) {
        // The bar's own pieces may be named after chapters too; they are not the button.
        if (view == excluded || !Visible(view) || [NSStringFromClass([view class]) containsString:@"PlayerBar"]) continue;
        if ([NSStringFromClass([view class]) rangeOfString:@"chapter" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [view.accessibilityIdentifier rangeOfString:@"chapter" options:NSCaseInsensitiveSearch].length) return view;
        UIView *found = FindChapterView(view, excluded, depth + 1);
        if (found) return found;
    }
    return nil;
}

/// The end of the chapter title. YouTube 21.47 shows it as plain labels in the
/// time row, optionally followed by a chevron.
static UIView *ChapterTitleEnd(UIView *container) {
    UILabel *title = Send0(container, @"currentTimeTitleLabel");
    if (![title isKindOfClass:[UILabel class]] || !Visible(title) || title.alpha < 0.01 || title.text.length == 0) return nil;
    UIView *chevron = nil;
    @try { chevron = [container valueForKey:@"_tappableChevronIconView"]; } @catch (__unused NSException *e) {}
    return [chevron isKindOfClass:[UIView class]] && Visible(chevron) && chevron.alpha >= 0.01 ? chevron : title;
}

static UIButton *MakeButton(UIView *container) {
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.image = [UIImage systemImageNamed:@"music.note" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]];
    config.imagePadding = 4;
    config.contentInsets = NSDirectionalEdgeInsetsMake(4, 8, 4, 8);
    config.baseForegroundColor = [UIColor whiteColor];
    config.background.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.accessibilityLabel = @"Songs";
    __weak UIView *weakContainer = container;
    [button addAction:[UIAction actionWithHandler:^(UIAction *action) {
        id player = PlayerForView(weakContainer);
        [MTPSongListViewController presentForVideoID:VideoID(player) player:player];
    }] forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static NSAttributedString *ButtonTitle(void) {
    return [[NSAttributedString alloc] initWithString:@"Songs" attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]}];
}

/// Changes the configuration only when needed: this runs during layout.
static void ShowTitle(UIButton *button, BOOL show) {
    if ((button.configuration.attributedTitle.length > 0) == show) return;
    UIButtonConfiguration *config = button.configuration;
    config.attributedTitle = show ? ButtonTitle() : nil;
    button.configuration = config;
}

static void UpdateButton(UIView *container) {
    [gViews addObject:container];
    UIButton *button = objc_getAssociatedObject(container, kButtonKey);
    if (SongsForPlayer(PlayerForView(container)).count == 0) { button.hidden = YES; return; }

    // In fullscreen (layout 3) YouTube hosts the row in peekableView.
    SEL layoutSel = NSSelectorFromString(@"layout");
    int layout = [container respondsToSelector:layoutSel] ? ((int (*)(id, SEL))objc_msgSend)(container, layoutSel) : 0;
    UIView *peekable = Send0(container, @"peekableView");
    UIView *host = layout == 3 && [peekable isKindOfClass:[UIView class]] ? peekable : container;

    UIView *anchor = ChapterTitleEnd(container) ?: FindChapterView(container, button, 0);
    if (!anchor) for (NSString *name in @[@"timestampGestureView", @"durationLabel"]) {
        UIView *view = Send0(container, name);
        if ([view isKindOfClass:[UIView class]] && Visible(view)) { anchor = view; break; }
    }
    if (!anchor) { button.hidden = YES; return; }
    if (!button) {
        button = MakeButton(container);
        objc_setAssociatedObject(container, kButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (button.superview != host) [host addSubview:button];
    button.hidden = NO;
    button.alpha = [objc_getAssociatedObject(container, kRowHiddenKey) boolValue] ? 0 : 1;

    CGRect anchorFrame = [anchor.superview convertRect:anchor.frame toView:host];
    CGFloat left = CGRectGetMaxX(anchorFrame) + 6, right = CGRectGetMaxX(host.bounds) - 6;
    NSMutableSet<UIView *> *siblings = [NSMutableSet setWithArray:container.subviews];
    [siblings addObjectsFromArray:host.subviews];
    for (UIView *view in siblings) {
        if (view == button || view == host || !Visible(view) || [anchor isDescendantOfView:view]) continue;
        CGRect frame = [view.superview convertRect:view.frame toView:host];
        BOOL sameRow = CGRectGetMinY(frame) < CGRectGetMidY(anchorFrame) && CGRectGetMaxY(frame) > CGRectGetMidY(anchorFrame);
        if (sameRow && CGRectGetMinX(frame) >= CGRectGetMaxX(anchorFrame) - 1) right = MIN(right, CGRectGetMinX(frame) - 6);
    }
    const CGFloat iconWidth = 30, height = 26;
    CGFloat width = iconWidth + 4 + ceil(ButtonTitle().size.width);
    BOOL fits = width <= right - left;
    ShowTitle(button, fits);
    if (!fits) {
        // Not enough room (long chapter title): icon only, beside the right-hand buttons.
        width = iconWidth;
        left = MAX(MIN(left, right - width), 0);
    }
    CGRect frame = CGRectMake(left, CGRectGetMidY(anchorFrame) - height / 2, width, height);
    if (!CGRectEqualToRect(button.frame, frame)) button.frame = frame;
}

static void SetRowVisible(UIView *container, BOOL visible) {
    objc_setAssociatedObject(container, kRowHiddenKey, @(!visible), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIButton *button = objc_getAssociatedObject(container, kButtonKey);
    button.alpha = visible ? 1 : 0;
}

// ---------------------------------------------------------------------------
// Installation
// ---------------------------------------------------------------------------

static BOOL HookLayout(NSString *className, void (*update)(UIView *)) {
    Class cls = NSClassFromString(className);
    if (!cls || ![cls isSubclassOfClass:[UIView class]]) return NO;
    SEL sel = @selector(layoutSubviews);
    __block void (*original)(id, SEL) = NULL;
    return MTPHookMethod(cls, sel, imp_implementationWithBlock(^(UIView *self) {
        original(self, sel);
        @try { update(self); } @catch (NSException *e) { MTPLog(@"songs: layout failed: %@", e); }
    }), (IMP *)&original);
}

static void HookRowVisibility(Class cls) {
    SEL peek = NSSelectorFromString(@"setPeekableViewVisible:");
    if (class_getInstanceMethod(cls, peek)) {
        __block void (*original)(id, SEL, BOOL) = NULL;
        MTPHookMethod(cls, peek, imp_implementationWithBlock(^(UIView *self, BOOL visible) {
            original(self, peek, visible);
            SetRowVisible(self, visible);
        }), (IMP *)&original);
    }
    SEL peekMatch = NSSelectorFromString(@"setPeekableViewVisible:fullscreenButtonVisibleShouldMatchPeekableView:");
    if (class_getInstanceMethod(cls, peekMatch)) {
        __block void (*original)(id, SEL, BOOL, BOOL) = NULL;
        MTPHookMethod(cls, peekMatch, imp_implementationWithBlock(^(UIView *self, BOOL visible, BOOL match) {
            original(self, peekMatch, visible, match);
            SetRowVisible(self, visible);
        }), (IMP *)&original);
    }
    SEL peekScrubber = NSSelectorFromString(@"peekWithShowScrubber:setControlsAbovePlayerBarVisible:");
    if (class_getInstanceMethod(cls, peekScrubber)) {
        __block void (*original)(id, SEL, BOOL, BOOL) = NULL;
        MTPHookMethod(cls, peekScrubber, imp_implementationWithBlock(^(UIView *self, BOOL scrubber, BOOL visible) {
            original(self, peekScrubber, scrubber, visible);
            SetRowVisible(self, visible);
        }), (IMP *)&original);
    }
    SEL hide = NSSelectorFromString(@"hideScrubber");
    if (class_getInstanceMethod(cls, hide)) {
        __block void (*original)(id, SEL) = NULL;
        MTPHookMethod(cls, hide, imp_implementationWithBlock(^(UIView *self) {
            original(self, hide);
            SetRowVisible(self, NO);
        }), (IMP *)&original);
    }
}

void MTPInstallSongChapters(void) {
    MTPCompat *compat = [MTPCompat shared];
    if (![compat mayInstallModule:MTPModuleSongs]) {
        [compat setStatus:@"Disabled: unverified YouTube version" forModule:MTPModuleSongs];
        return;
    }
    gViews = [NSHashTable weakObjectsHashTable];
    NSMutableArray *notes = [NSMutableArray array];
    if (HookLayout(@"YTInlinePlayerBarContainerView", UpdateButton)) {
        HookRowVisibility(NSClassFromString(@"YTInlinePlayerBarContainerView"));
        [notes addObject:@"Songs button active"];
    } else {
        [notes addObject:@"Songs button unavailable: player controls not found"];
    }
    BOOL modular = HookLayout(@"YTModularPlayerBarView", UpdateMarkers);
    BOOL segmentable = HookLayout(@"YTSegmentableInlinePlayerBarView", UpdateMarkers);
    [notes addObject:modular || segmentable ? @"scrub bar markers active" : @"scrub bar markers unavailable: bar not found"];
    [[NSNotificationCenter defaultCenter] addObserverForName:MTPSongsChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        for (UIView *view in gViews.allObjects) [view setNeedsLayout];
    }];
    [compat setStatus:[notes componentsJoinedByString:@"; "] forModule:MTPModuleSongs];
}
