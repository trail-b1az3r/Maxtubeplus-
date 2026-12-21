#import <UIKit/UIKit.h>

/// The songs of the playing video. Tapping one jumps to it.
@interface MTPSongListViewController : UITableViewController
+ (void)presentForVideoID:(NSString *)videoID player:(id)player;
@end
