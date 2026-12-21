#import "../Common/MTPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// A video's description and chapters, from YouTube's public watch-page data
/// (youtubei/v1/next). No account data is sent.
@interface MTPVideoDetails : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *channelName;
/// Description as YouTube shows it, with links attached.
@property (nonatomic, copy) NSAttributedString *descriptionText;
/// Description with every shortened link replaced by its full URL (for parsing).
@property (nonatomic, copy) NSString *expandedDescription;
/// The video's chapters, one "m:ss title" line each.
@property (nonatomic, copy) NSString *chapterLines;
@end

@interface MTPVideoDetailsProvider : NSObject
+ (instancetype)shared;
/// Completion runs on the main queue; nil when the video can't be loaded.
- (void)detailsForVideoID:(NSString *)videoID completion:(void (^)(MTPVideoDetails *_Nullable details))completion;
@end

NS_ASSUME_NONNULL_END
