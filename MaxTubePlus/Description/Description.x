// "Read description" in the ⋯ menu of video thumbnails (and of the player).
// Uses MTPContext's shared sheet decoration, so there are no extra hooks.

#import "MTPDescriptionViewController.h"
#import "../Common/MTPContext.h"

void MTPInstallDescription(void) {
    MTPCompat *compat = [MTPCompat shared];
    if (![compat mayInstallModule:MTPModuleDescription]) {
        [compat setStatus:@"Disabled: unverified YouTube version" forModule:MTPModuleDescription];
        return;
    }
    [MTPContext addSheetDecorator:^(id sheet, MTPItemContext *context) {
        NSString *videoID = context.videoID;
        if (!videoID || ![MTPPrefs boolForKey:MTPKeyDescriptionMenu] || ![sheet respondsToSelector:@selector(addAction:)]) return;
        id action = [MTPContext makeSheetActionWithTitle:@"Read description" symbol:@"text.alignleft" handler:^{
            // Let YouTube's menu finish closing before presenting.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [MTPDescriptionViewController presentForVideoID:videoID];
            });
        }];
        if (action) [sheet performSelector:@selector(addAction:) withObject:action];
    }];
    [compat setStatus:@"Active: menu action" forModule:MTPModuleDescription];
}
