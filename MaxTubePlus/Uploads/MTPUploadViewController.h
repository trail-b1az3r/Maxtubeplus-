#import <UIKit/UIKit.h>

/// Picks a video and a Short (from Photos or Files) and takes both to
/// YouTube's own uploader, one right after the other.
@interface MTPUploadViewController : UITableViewController
+ (void)presentFromTop;
@end

/// Opens YouTube's own Create screen. Returns NO if the + tab can't be found.
BOOL MTPOpenYouTubeCreate(void);
