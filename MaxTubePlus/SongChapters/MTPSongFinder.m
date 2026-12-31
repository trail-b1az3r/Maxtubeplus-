#import "MTPSongFinder.h"
#import "../Description/MTPVideoDetails.h"
#import "../Downloads/MTPDownloadManager.h"
#import <AVFoundation/AVFoundation.h>

NSNotificationName const MTPSongsChangedNotification = @"MTPSongsChangedNotification";

static const NSUInteger kMaxSongs = 200;
static const NSUInteger kMaxSongsBySound = 100;
static const NSUInteger kQuickLookups = 15;             // iTunes allows about 20 lookups a minute;
static const NSTimeInterval kLookupInterval = 3.2;      // longer lists are paced to stay below that
static const NSUInteger kMaxListBytes = 256 * 1024;
static const NSTimeInterval kMaxVideoSeconds = 2 * 3600;

@implementation MTPSongChapter
- (BOOL)located { return _start >= 0; }
@end

@interface MTPSongResult : NSObject
@property (nonatomic, copy) NSArray<MTPSongChapter *> *songs;
@property (nonatomic, copy) NSString *message;
@end
@implementation MTPSongResult
@end

#pragma mark - Audio

/// Streams a local audio file as mono float PCM at the fingerprint rate.
static BOOL ReadAudio(NSURL *file, BOOL (^consume)(const float *samples, size_t count)) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:nil];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:asset error:nil] : nil;
    if (!reader) return NO;
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(MTP_FP_SAMPLE_RATE), AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO,
    }];
    output.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:output]) return NO;
    [reader addOutput:output];
    if (![reader startReading]) return NO;
    BOOL ok = YES;
    while (ok) {
        @autoreleasepool {
            CMSampleBufferRef buffer = [output copyNextSampleBuffer];
            if (!buffer) break;
            CMBlockBufferRef block = CMSampleBufferGetDataBuffer(buffer);
            size_t length = block ? CMBlockBufferGetDataLength(block) : 0;
            NSMutableData *bytes = [NSMutableData dataWithLength:length];
            if (length && CMBlockBufferCopyDataBytes(block, 0, length, bytes.mutableBytes) == kCMBlockBufferNoErr)
                ok = consume(bytes.bytes, length / sizeof(float));
            CFRelease(buffer);
        }
    }
    if (!ok) [reader cancelReading];
    return ok && reader.status == AVAssetReaderStatusCompleted;
}

#pragma mark - Lookups

static NSString *Pick(NSDictionary *json, NSString *key) { return [json[key] isKindOfClass:[NSString class]] ? json[key] : nil; }

static NSURL *BuildURL(NSString *base, NSDictionary<NSString *, NSString *> *query) {
    NSURLComponents *components = [NSURLComponents componentsWithString:base];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *name in query) [items addObject:[NSURLQueryItem queryItemWithName:name value:query[name]]];
    components.queryItems = items;
    return components.URL;
}

/// The link's own name for the song, e.g. "Never Gonna Give You Up".
static NSURL *OEmbedURL(NSURL *link) {
    NSString *host = link.host.lowercaseString ?: @"";
    if ([host hasSuffix:@"spotify.com"]) return BuildURL(@"https://open.spotify.com/oembed", @{@"url": link.absoluteString});
    if ([host hasSuffix:@"soundcloud.com"]) return BuildURL(@"https://soundcloud.com/oembed", @{@"url": link.absoluteString, @"format": @"json"});
    if ([host hasSuffix:@"youtube.com"] || [host isEqualToString:@"youtu.be"])
        return BuildURL(@"https://www.youtube.com/oembed", @{@"url": [link.absoluteString stringByReplacingOccurrencesOfString:@"music.youtube.com" withString:@"www.youtube.com"], @"format": @"json"});
    return nil;
}

/// Apple Music links carry the exact track: …?i=<id> or …/song/<name>/<id>.
static NSString *AppleTrackID(NSURL *link) {
    if (![link.host.lowercaseString hasSuffix:@"apple.com"]) return nil;
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:link resolvingAgainstBaseURL:NO].queryItems)
        if ([item.name isEqualToString:@"i"] && item.value.longLongValue > 0) return item.value;
    return [link.path containsString:@"/song/"] && link.lastPathComponent.longLongValue > 0 ? link.lastPathComponent : nil;
}

/// Drops "(Official Video)", "[NCS Release]" and similar, which confuse the search.
static NSString *SearchTerm(NSString *title) {
    NSString *clean = [title stringByReplacingOccurrencesOfString:@"[\\(\\[【][^\\)\\]】]*[\\)\\]】]" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)];
    clean = [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return clean.length ? clean : title;
}

#pragma mark - Finder

@implementation MTPSongFinder {
    NSCache<NSString *, MTPSongResult *> *_results;
    NSMutableSet<NSString *> *_running;
    NSURLSession *_session;       // lookups and previews
    NSURLSession *_audioSession;  // the video's audio
    dispatch_queue_t _queue;
    NSString *_currentVideoID;    // guarded by @synchronized(self)
}

+ (instancetype)shared {
    static MTPSongFinder *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _results = [NSCache new];
        _results.countLimit = 100;
        _running = [NSMutableSet set];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 15;
        _session = [NSURLSession sessionWithConfiguration:config];
        _queue = dispatch_queue_create("com.maxtubeplus.songs", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        // Turning a setting on or off applies to the current video too.
        [[NSNotificationCenter defaultCenter] addObserverForName:MTPPrefsChangedNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            NSString *key = note.userInfo[@"key"];
            if (![key hasPrefix:@"songs."] && ![key isEqualToString:@"*"]) return;
            [self->_results removeAllObjects];
            [self notify];
        }];
    }
    return self;
}

- (NSArray<MTPSongChapter *> *)songsForVideoID:(NSString *)videoID {
    if (!videoID || ![MTPPrefs boolForKey:MTPKeySongChapters]) return @[];
    return [_results objectForKey:videoID].songs ?: @[];
}

- (NSString *)messageForVideoID:(NSString *)videoID { return videoID ? [_results objectForKey:videoID].message : nil; }

- (void)notify { [[NSNotificationCenter defaultCenter] postNotificationName:MTPSongsChangedNotification object:self]; }

/// Main queue.
- (void)publish:(NSArray<MTPSongChapter *> *)songs message:(NSString *)message videoID:(NSString *)videoID {
    MTPSongResult *result = [MTPSongResult new];
    result.songs = [songs sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(MTPSongChapter *a, MTPSongChapter *b) {
        if (a.located != b.located) return a.located ? NSOrderedAscending : NSOrderedDescending;
        if (!a.located || a.start == b.start) return NSOrderedSame;
        return a.start < b.start ? NSOrderedAscending : NSOrderedDescending;
    }];
    result.message = message;
    [_results setObject:result forKey:videoID];
    [self notify];
}

- (void)findSongsForVideoID:(NSString *)videoID player:(id)player duration:(NSTimeInterval)duration {
    if (![MTPPrefs boolForKey:MTPKeySongChapters] || !mtp_is_video_id(videoID.UTF8String)) return;
    @synchronized (self) { _currentVideoID = [videoID copy]; }
    if ([_results objectForKey:videoID] || [_running containsObject:videoID]) return;
    [_running addObject:videoID];
    __weak id weakPlayer = player;
    [[MTPVideoDetailsProvider shared] detailsForVideoID:videoID completion:^(MTPVideoDetails *details) {
        NSArray<MTPSongChapter *> *songs = details ? [self songsInDetails:details list:nil] : @[];
        [self publish:songs message:nil videoID:videoID];
        char link[64];
        if (!details) {
            [self forgetSoon:videoID];
        } else if (mtp_song_list_link(details.expandedDescription.UTF8String, link, sizeof(link))) {
            [self loadList:[NSURL URLWithString:@(link)] completion:^(NSString *list) {
                NSArray *listed = list ? [self songsInDetails:details list:list] : @[];
                NSArray *all = [songs arrayByAddingObjectsFromArray:listed];
                [self publish:all message:nil videoID:videoID];
                if (!list) [self forgetSoon:videoID];
                [self locate:all videoID:videoID player:weakPlayer duration:duration];
            }];
            return;
        }
        [self locate:songs videoID:videoID player:weakPlayer duration:duration];
    }];
}

/// Keeps an incomplete result for a while, so a flaky connection can't cause a request per layout pass.
- (void)forgetSoon:(NSString *)videoID {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![self->_running containsObject:videoID]) [self->_results removeObjectForKey:videoID];
    });
}

- (void)locate:(NSArray<MTPSongChapter *> *)songs videoID:(NSString *)videoID player:(id)player duration:(NSTimeInterval)duration {
    NSUInteger unlocated = 0;
    for (MTPSongChapter *song in songs) if (!song.located) unlocated++;
    if (unlocated == 0 || ![MTPPrefs boolForKey:MTPKeySongsListen]) { [_running removeObject:videoID]; return; }
    [self listenForSongs:songs videoID:videoID player:player duration:duration];
}

/// Loads a Pastebin song list as text. Completion runs on the main queue; nil on failure.
- (void)loadList:(NSURL *)url completion:(void (^)(NSString *list))completion {
    [[_session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        NSString *list = nil;
        // A removed or blocked paste answers with a web page instead of plain text.
        if (!error && status == 200 && data.length <= kMaxListBytes && [response.MIMEType isEqualToString:@"text/plain"])
            list = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!list) MTPLog(@"songs: list not loaded (%ld): %@", (long)status, error);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(list); });
    }] resume];
}

/// The songs in the description or, when given, in the list it links to.
- (NSArray<MTPSongChapter *> *)songsInDetails:(MTPVideoDetails *)details list:(NSString *)list {
    MTPSong *parsed = calloc(kMaxSongs, sizeof(MTPSong));
    if (!parsed) return @[];
    const char *description = details.expandedDescription.UTF8String, *chapters = details.chapterLines.UTF8String;
    size_t count = list ? mtp_song_list_parse(list.UTF8String, description, chapters, parsed, kMaxSongs)
                        : mtp_songs_parse(description, chapters, parsed, kMaxSongs);
    NSMutableArray *songs = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        MTPSongChapter *song = [MTPSongChapter new];
        song.title = @(parsed[i].title) ?: @"";
        song.link = parsed[i].url[0] ? [NSURL URLWithString:@(parsed[i].url) ?: @""] : nil;
        song.start = parsed[i].start;
        song.end = parsed[i].end;
        song.chapter = parsed[i].chapter[0] ? @(parsed[i].chapter) : nil;
        song.chapterStart = parsed[i].chapterStart;
        song.chapterEnd = parsed[i].chapterEnd;
        [songs addObject:song];
    }
    free(parsed);
    return songs;
}

#pragma mark Finding by sound

- (void)finish:(NSArray<MTPSongChapter *> *)songs message:(NSString *)message videoID:(NSString *)videoID {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_running removeObject:videoID];
        if ([MTPPrefs boolForKey:MTPKeySongChapters]) [self publish:songs message:message videoID:videoID];
    });
}

- (BOOL)isCurrent:(NSString *)videoID { @synchronized (self) { return [_currentVideoID isEqualToString:videoID]; } }

/// Main queue: reads the stream URL from the player, then works in the background.
- (void)listenForSongs:(NSArray<MTPSongChapter *> *)songs videoID:(NSString *)videoID player:(id)player duration:(NSTimeInterval)duration {
    NSURL *audio = player ? [MTPDownloadManager smallestAudioURLFromPlayer:player videoID:videoID] : nil;
    NSString *problem = nil;
    if (duration > kMaxVideoSeconds) problem = @"Finding songs by sound is limited to videos under 2 hours.";
    else if (!audio) problem = @"YouTube didn't provide this video's audio, so songs without timestamps couldn't be found by sound.";
    if (problem) { [self finish:songs message:problem videoID:videoID]; return; }
    [self publish:songs message:@"Finding songs by sound…" videoID:videoID];
    BOOL cellular = [MTPPrefs boolForKey:MTPKeySongsListenCellular];
    dispatch_async(_queue, ^{ [self locateSongs:songs videoID:videoID audio:audio cellular:cellular]; });
}

/// Blocking GET for the serial background queue.
- (NSData *)fetch:(NSURL *)url { return [self fetch:url session:_session]; }

- (NSData *)fetch:(NSURL *)url session:(NSURLSession *)session {
    if (!url) return nil;
    __block NSData *result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && [response isKindOfClass:[NSHTTPURLResponse class]] && [(NSHTTPURLResponse *)response statusCode] == 200) result = data;
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER); // bounded by the session's timeouts
    return result;
}

- (NSDictionary *)fetchJSON:(NSURL *)url {
    NSData *data = [self fetch:url];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

/// Preview clips that may be this song; fills in a missing title.
- (NSArray<NSURL *> *)previewsForSong:(MTPSongChapter *)song {
    NSString *trackID = AppleTrackID(song.link);
    NSDictionary *json = nil;
    if (trackID) {
        NSString *country = song.link.pathComponents.count > 1 && [song.link.pathComponents[1] length] == 2 ? song.link.pathComponents[1] : @"us";
        json = [self fetchJSON:BuildURL(@"https://itunes.apple.com/lookup", @{@"id": trackID, @"country": country})];
    } else {
        NSDictionary *embed = [self fetchJSON:OEmbedURL(song.link)];
        NSString *name = Pick(embed, @"title"), *author = Pick(embed, @"author_name");
        NSString *term = song.title;
        // The link's own name wins unless the description already contains it
        // (usually with the artist, which Spotify leaves out).
        if (name.length && ![term localizedCaseInsensitiveContainsString:name]) {
            BOOL hasArtist = !author || [name localizedCaseInsensitiveContainsString:author] || [name containsString:@" - "];
            term = hasArtist ? name : [NSString stringWithFormat:@"%@ %@", name, author];
            if (!song.title.length) song.title = name;
        }
        if (!term.length) return @[];
        json = [self fetchJSON:BuildURL(@"https://itunes.apple.com/search", @{@"term": SearchTerm(term), @"media": @"music", @"entity": @"song", @"limit": @"3"})];
    }
    NSMutableOrderedSet *urls = [NSMutableOrderedSet orderedSet];
    NSArray *results = [json[@"results"] isKindOfClass:[NSArray class]] ? json[@"results"] : @[];
    for (NSDictionary *entry in results) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSURL *url = [NSURL URLWithString:Pick(entry, @"previewUrl") ?: @""];
        if (![url.scheme isEqualToString:@"https"]) continue;
        [urls addObject:url];
        if (!song.title.length && Pick(entry, @"trackName")) song.title = [NSString stringWithFormat:@"%@ - %@", Pick(entry, @"artistName") ?: @"", Pick(entry, @"trackName")];
    }
    return urls.array;
}

- (NSURL *)downloadAudio:(NSURL *)audio cellular:(BOOL)cellular error:(NSError **)errorOut {
    if (!_audioSession || _audioSession.configuration.allowsExpensiveNetworkAccess != cellular) {
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.allowsExpensiveNetworkAccess = cellular;
        config.timeoutIntervalForRequest = 30;
        config.timeoutIntervalForResource = 600;
        [_audioSession finishTasksAndInvalidate];
        _audioSession = [NSURLSession sessionWithConfiguration:config];
    }
    __block NSURL *file = nil;
    __block NSError *failure = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[_audioSession downloadTaskWithURL:audio completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        if (location && !error && (status == 200 || status == 206)) {
            NSURL *target = [self temporaryFile];
            if ([[NSFileManager defaultManager] moveItemAtURL:location toURL:target error:&failure]) file = target;
        } else {
            failure = error ?: [NSError errorWithDomain:NSURLErrorDomain code:status userInfo:nil];
        }
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (errorOut) *errorOut = failure;
    return file;
}

- (NSURL *)temporaryFile {
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"mtp-song-%@.m4a", [NSUUID UUID].UUIDString]]];
}

static NSArray<MTPSongChapter *> *CopySongs(NSArray<MTPSongChapter *> *songs) {
    NSMutableArray *copies = [NSMutableArray array];
    for (MTPSongChapter *song in songs) {
        MTPSongChapter *copy = [MTPSongChapter new];
        copy.title = song.title; copy.link = song.link; copy.start = song.start; copy.end = song.end;
        copy.foundBySound = song.foundBySound;
        copy.chapter = song.chapter; copy.chapterStart = song.chapterStart; copy.chapterEnd = song.chapterEnd;
        [copies addObject:copy];
    }
    return copies;
}

/// Downloads and fingerprints the video's audio. NULL with a message on failure;
/// the message is nil when the user moved on to another video.
- (MTPFingerprinter *)fingerprintAudio:(NSURL *)audio videoID:(NSString *)videoID cellular:(BOOL)cellular message:(NSString **)message {
    NSError *error = nil;
    NSURL *file = [self downloadAudio:audio cellular:cellular error:&error];
    if (!file) {
        MTPLog(@"songs: audio download failed: %@", error);
        *message = @"Couldn't download this video's audio, so songs without timestamps couldn't be found by sound.";
        if (!cellular && [error.userInfo[NSURLErrorNetworkUnavailableReasonKey] integerValue] == NSURLErrorNetworkUnavailableReasonExpensive && error.userInfo[NSURLErrorNetworkUnavailableReasonKey])
            *message = @"Finding songs by sound waits for Wi-Fi. You can allow cellular data in Settings › MaxTubePlus › Descriptions & Songs.";
        return NULL;
    }
    MTPFingerprinter *video = mtp_fp_create();
    BOOL ok = video && ReadAudio(file, ^BOOL(const float *pcm, size_t count) { return [self isCurrent:videoID] && mtp_fp_feed(video, pcm, count); });
    [[NSFileManager defaultManager] removeItemAtURL:file error:nil];
    if (ok) return video;
    mtp_fp_free(video);
    *message = [self isCurrent:videoID] ? @"This video's audio couldn't be read, so songs without timestamps couldn't be found by sound." : nil;
    return NULL;
}

/// Background queue. Works on copies: published songs belong to the main queue.
/// One song at a time, so a long list needs no more memory than a short one and
/// shows each song as soon as it is found.
- (void)locateSongs:(NSArray<MTPSongChapter *> *)published videoID:(NSString *)videoID audio:(NSURL *)audio cellular:(BOOL)cellular {
    NSArray<MTPSongChapter *> *songs = CopySongs(published);
    NSUInteger total = 0, searched = 0, found = 0;
    for (MTPSongChapter *song in songs) if (!song.located) total++;
    total = MIN(total, kMaxSongsBySound);
    MTPFingerprinter *video = NULL;
    const MTPLandmark *landmarks = NULL;
    size_t landmarkCount = 0;
    NSString *problem = nil;
    BOOL moved = NO;
    NSDate *lastLookup = nil;

    for (MTPSongChapter *song in songs) {
        if (song.located || searched >= total) continue;
        if (total > kQuickLookups && lastLookup) {
            NSTimeInterval wait = kLookupInterval + lastLookup.timeIntervalSinceNow;
            if (wait > 0) [NSThread sleepForTimeInterval:wait];
        }
        if (![self isCurrent:videoID]) { moved = YES; break; }
        lastLookup = [NSDate date];
        searched++;
        int best = 0;
        for (NSURL *url in [self previewsForSong:song]) @autoreleasepool {
            // Once the video's audio is in use, previews follow the same cellular setting.
            NSData *data = [self fetch:url session:video ? _audioSession : _session];
            NSURL *file = [self temporaryFile];
            if (![data writeToURL:file atomically:YES]) continue;
            NSMutableData *samples = [NSMutableData data];
            BOOL ok = ReadAudio(file, ^BOOL(const float *pcm, size_t count) { [samples appendBytes:pcm length:count * sizeof(float)]; return YES; });
            [[NSFileManager defaultManager] removeItemAtURL:file error:nil];
            if (!ok || !samples.length) continue;
            if (!video) { // only now is there a reason to download the video's audio
                video = [self fingerprintAudio:audio videoID:videoID cellular:cellular message:&problem];
                if (!video) { moved = problem == nil; break; }
                landmarks = mtp_fp_finish(video, &landmarkCount);
            }
            // A list that names the chapter narrows the search to it, with some slack at both ends.
            double from = song.chapterStart > 0 ? MAX(song.chapterStart - 5, 0) : 0, to = song.chapterEnd > 0 ? song.chapterEnd + 5 : -1;
            MTPSongMatch match;
            if (!mtp_fp_match_between(samples.bytes, samples.length / sizeof(float), landmarks, landmarkCount, from, to, &match) || match.score <= best) continue;
            if (best == 0) found++;
            best = match.score;
            song.start = match.start;
            song.end = match.end;
            song.foundBySound = YES;
        }
        if (moved || problem) break;
        if (total > kQuickLookups && (best || searched % 5 == 0)) {
            NSArray *copies = CopySongs(songs);
            NSString *progress = [NSString stringWithFormat:@"Finding songs by sound… %lu of %lu checked, %lu found.", (unsigned long)searched, (unsigned long)total, (unsigned long)found];
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([MTPPrefs boolForKey:MTPKeySongChapters] && [self->_running containsObject:videoID]) [self publish:copies message:progress videoID:videoID];
            });
        }
    }
    BOOL listened = video != NULL;
    mtp_fp_free(video);
    if (moved) { [self abandon:videoID]; return; }
    MTPLog(@"songs: %@ located %lu of %lu by sound", videoID, (unsigned long)found, (unsigned long)searched);
    if (!problem) problem = listened ? @"These songs weren't recognized in the video's audio." : @"No previews were found for these songs, so they couldn't be found by sound.";
    [self finish:songs message:problem videoID:videoID];
}

/// The user moved on to another video; allow a fresh start if they come back.
- (void)abandon:(NSString *)videoID {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_running removeObject:videoID];
        [self->_results removeObjectForKey:videoID];
    });
}

@end
