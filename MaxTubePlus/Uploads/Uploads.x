// "Upload video + Short" in the Create menu.
//
// YouTube's upload endpoint needs the signed-in session of its own uploader,
// so MaxTubePlus prepares the files (Files -> Photos) and hands over to that
// uploader instead of re-implementing it.
//  * Builds where + opens a menu: the action is added to that menu.
//  * Builds where + opens the camera: touch and hold the + tab.

#import <objc/runtime.h>
#import <objc/message.h>
#import "MTPUploadViewController.h"
#import "../Common/MTPContext.h"

static const void *kGestureKey = &kGestureKey;
static __weak UIView *gCreateTab;

static id Send0(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return (target && [target respondsToSelector:sel]) ? ((id (*)(id, SEL))objc_msgSend)(target, sel) : nil;
}

static BOOL IsCreateTab(UIView *view) {
    // + is an icon-only tab: YouTube clears its renderer, so ask the view first.
    id identifier = Send0(view, @"pivotIdentifier") ?: Send0(Send0(view, @"renderer"), @"pivotIdentifier");
    return [identifier isKindOfClass:[NSString class]] && [identifier isEqualToString:@"FEuploads"];
}

void MTPPresentUploader(void) { [MTPUploadViewController presentFromTop]; }

BOOL MTPOpenYouTubeCreate(void) {
    UIView *tab = gCreateTab;
    if (!tab.window) return NO;
    SEL tap = NSSelectorFromString(@"doTap");
    if ([tab respondsToSelector:tap]) {
        ((void (*)(id, SEL))objc_msgSend)(tab, tap);
        return YES;
    }
    id button = Send0(tab, @"navigationButton");
    if (![button isKindOfClass:[UIControl class]] || [[button allTargets] count] == 0) return NO;
    [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    return YES;
}

@interface MTPCreateTabHold : NSObject
@end
@implementation MTPCreateTabHold
+ (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan && [MTPPrefs boolForKey:MTPKeyUploadsMenu]) MTPPresentUploader();
}
@end

static void UpdateTab(UIView *tab) {
    BOOL create = IsCreateTab(tab);
    UILongPressGestureRecognizer *gesture = objc_getAssociatedObject(tab, kGestureKey);
    if (create) gCreateTab = tab;
    if (create && !gesture) {
        gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:[MTPCreateTabHold class] action:@selector(held:)];
        [tab addGestureRecognizer:gesture];
        // YouTube's own long press on this tab only repeats a tap; let ours win.
        @try {
            UIGestureRecognizer *own = [tab valueForKey:@"_longGesture"];
            if ([own isKindOfClass:[UIGestureRecognizer class]]) [own requireGestureRecognizerToFail:gesture];
        } @catch (__unused NSException *e) {}
        objc_setAssociatedObject(tab, kGestureKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    gesture.enabled = create && [MTPPrefs boolForKey:MTPKeyUploadsMenu]; // tab views are reused for other tabs
}

/// The Create menu, recognised by where it was opened from or (English) by its actions.
static BOOL IsCreateMenu(id sheet, MTPItemContext *context) {
    if (context.fromCreateTab) return YES;
    if (context.videoID) return NO;
    NSArray *actions = [sheet respondsToSelector:@selector(actions)] ? [sheet performSelector:@selector(actions)] : nil;
    for (id action in actions) {
        NSString *title = [MTPContext titleOfSheetAction:action].lowercaseString;
        if ([title isEqualToString:@"upload a video"] || [title isEqualToString:@"create a short"]) return YES;
    }
    return NO;
}

void MTPInstallUploads(void) {
    MTPCompat *compat = [MTPCompat shared];
    if (![compat mayInstallModule:MTPModuleUploads]) {
        [compat setStatus:@"Disabled: unverified YouTube version" forModule:MTPModuleUploads];
        return;
    }
    [MTPContext addSheetDecorator:^(id sheet, MTPItemContext *context) {
        if (![MTPPrefs boolForKey:MTPKeyUploadsMenu] || ![sheet respondsToSelector:@selector(addAction:)] || !IsCreateMenu(sheet, context)) return;
        id action = [MTPContext makeSheetActionWithTitle:@"Upload video + Short" symbol:@"square.and.arrow.up.on.square" handler:^{
            // Let YouTube's menu finish closing before presenting.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MTPPresentUploader(); });
        }];
        if (action) [sheet performSelector:@selector(addAction:) withObject:action];
    }];

    BOOL tab = NO;
    Class cls = MTPClassWithSelectors(@"YTPivotBarItemView", @[@"renderer", @"navigationButton"]);
    if (cls) {
        SEL sel = @selector(layoutSubviews);
        __block void (*original)(id, SEL) = NULL;
        tab = MTPHookMethod(cls, sel, imp_implementationWithBlock(^(UIView *self) {
            original(self, sel);
            UpdateTab(self);
        }), (IMP *)&original);
        [[NSNotificationCenter defaultCenter] addObserverForName:MTPPrefsChangedNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            [gCreateTab setNeedsLayout];
        }];
    }
    [compat setStatus:tab ? @"Active: Create menu + touch and hold on the + tab" : @"Active: Create menu only (+ tab not found)" forModule:MTPModuleUploads];
}
