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

static BOOL IsCreateTab(UIView *view) {
    SEL rendererSel = NSSelectorFromString(@"renderer"), idSel = NSSelectorFromString(@"pivotIdentifier");
    id renderer = [view respondsToSelector:rendererSel] ? ((id (*)(id, SEL))objc_msgSend)(view, rendererSel) : nil;
    id identifier = [renderer respondsToSelector:idSel] ? ((id (*)(id, SEL))objc_msgSend)(renderer, idSel) : nil;
    return [identifier isKindOfClass:[NSString class]] && [identifier isEqualToString:@"FEuploads"];
}

void MTPPresentUploader(void) { [MTPUploadViewController presentFromTop]; }

BOOL MTPOpenYouTubeCreate(void) {
    UIView *tab = gCreateTab;
    if (!tab.window) return NO;
    SEL sel = NSSelectorFromString(@"navigationButton");
    id button = [tab respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(tab, sel) : nil;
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
        objc_setAssociatedObject(tab, kGestureKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    gesture.enabled = create; // tab views are reused for other tabs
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
        id action = [MTPContext makeSheetActionWithTitle:@"Upload video + Short" iconType:0 handler:^{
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
    }
    [compat setStatus:tab ? @"Active: Create menu + touch and hold on the + tab" : @"Active: Create menu only (+ tab not found)" forModule:MTPModuleUploads];
}
