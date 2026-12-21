#import <UIKit/UIKit.h>

/// Shows a video's description without opening the video.
@interface MTPDescriptionViewController : UIViewController
+ (void)presentForVideoID:(NSString *)videoID;
@end
