#import "../Common/MTPCommon.h"
#import "../Core/MTPSongs.h"

NS_ASSUME_NONNULL_BEGIN

@interface MTPSongChapter : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSURL *link;
@property (nonatomic) NSTimeInterval start;  // < 0 when the position is unknown
@property (nonatomic) NSTimeInterval end;    // < 0 when it runs to the end of the video
@property (nonatomic) BOOL foundBySound;
/// The chapter a song list puts the song in, for songs without an exact position.
@property (nonatomic, copy, nullable) NSString *chapter;
@property (nonatomic) NSTimeInterval chapterStart, chapterEnd; // < 0 when unknown
@property (nonatomic, readonly) BOOL located;
@end

/// Posted on the main queue; `object` is the finder.
extern NSNotificationName const MTPSongsChangedNotification;

/// Finds the songs in a video's description, or in the Pastebin list its music
/// line links to, and where they play.
/// Main queue only.
@interface MTPSongFinder : NSObject
+ (instancetype)shared;
/// Starts looking for the video in `player`; does nothing if already done.
- (void)findSongsForVideoID:(NSString *)videoID player:(id)player duration:(NSTimeInterval)duration;
/// Songs known so far, located ones first.
- (NSArray<MTPSongChapter *> *)songsForVideoID:(nullable NSString *)videoID;
/// Progress or failure of the search by sound, for display. nil when there is nothing to say.
- (nullable NSString *)messageForVideoID:(nullable NSString *)videoID;
@end

NS_ASSUME_NONNULL_END
