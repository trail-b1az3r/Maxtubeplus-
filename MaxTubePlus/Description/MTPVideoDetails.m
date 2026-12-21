#import "MTPVideoDetails.h"

@implementation MTPVideoDetails
@end

#pragma mark - JSON helpers (every value is type-checked; the format can change)

static id Dig(id object, NSArray *path) {
    for (id key in path) {
        if ([key isKindOfClass:[NSString class]]) object = [object isKindOfClass:[NSDictionary class]] ? object[key] : nil;
        else object = [object isKindOfClass:[NSArray class]] && [key unsignedIntegerValue] < [object count] ? object[[key unsignedIntegerValue]] : nil;
        if (!object) return nil;
    }
    return object;
}

static NSString *String(id object) { return [object isKindOfClass:[NSString class]] ? object : nil; }

static NSString *Text(id object) {
    NSString *simple = String(Dig(object, @[@"simpleText"]));
    if (simple) return simple;
    NSMutableString *joined = [NSMutableString string];
    NSArray *runs = Dig(object, @[@"runs"]);
    if ([runs isKindOfClass:[NSArray class]]) for (id run in runs) [joined appendString:String(Dig(run, @[@"text"])) ?: @""];
    return joined.length ? joined : nil;
}

/// Collects every dictionary stored under `name`, in document order.
static void Collect(id object, NSString *name, NSMutableArray *found, int depth) {
    if (depth > 60) return;
    if ([object isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in object) {
            id value = object[key];
            if ([key isEqualToString:name] && [value isKindOfClass:[NSDictionary class]]) [found addObject:value];
            else Collect(value, name, found, depth + 1);
        }
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in object) Collect(value, name, found, depth + 1);
    }
}

/// youtube.com/redirect?…&q=<target> -> target
static NSString *Unwrap(NSString *url) {
    NSURLComponents *components = [NSURLComponents componentsWithString:url];
    if (![components.path isEqualToString:@"/redirect"]) return url;
    for (NSURLQueryItem *item in components.queryItems) if ([item.name isEqualToString:@"q"] && item.value.length) return item.value;
    return url;
}

static NSURL *WebURL(NSString *string) {
    NSURL *url = [NSURL URLWithString:string];
    NSString *scheme = url.scheme.lowercaseString;
    return [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"] ? url : nil;
}

static void ReadDescription(NSDictionary *attributed, MTPVideoDetails *details) {
    NSString *content = String(attributed[@"content"]) ?: @"";
    NSMutableAttributedString *display = [[NSMutableAttributedString alloc] initWithString:content];
    NSMutableString *expanded = [content mutableCopy];
    NSArray *runs = attributed[@"commandRuns"];
    runs = [runs isKindOfClass:[NSArray class]] ? runs : @[];
    NSMutableArray *valid = [NSMutableArray array];
    for (id run in runs) {
        id start = Dig(run, @[@"startIndex"]), length = Dig(run, @[@"length"]);
        if (![start isKindOfClass:[NSNumber class]] || ![length isKindOfClass:[NSNumber class]]) continue;
        if ([start integerValue] < 0 || [length integerValue] <= 0 || [start unsignedIntegerValue] + [length unsignedIntegerValue] > content.length) continue;
        [valid addObject:run];
    }
    // Back to front, so earlier ranges stay correct while text is replaced.
    [valid sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"startIndex"] compare:a[@"startIndex"]]; }];
    for (NSDictionary *run in valid) {
        NSRange range = NSMakeRange([run[@"startIndex"] unsignedIntegerValue], [run[@"length"] unsignedIntegerValue]);
        NSDictionary *command = Dig(run, @[@"onTap", @"innertubeCommand"]);
        NSString *external = String(Dig(command, @[@"urlEndpoint", @"url"]));
        NSString *watchID = String(Dig(command, @[@"watchEndpoint", @"videoId"]));
        if (external) {
            external = Unwrap(external);
            NSURL *url = WebURL(external);
            if (!url) continue;
            [display addAttribute:NSLinkAttributeName value:url range:range];
            [expanded replaceCharactersInRange:range withString:external];
        } else if (mtp_is_video_id(watchID.UTF8String)) {
            id offset = Dig(command, @[@"watchEndpoint", @"startTimeSeconds"]);
            NSInteger seconds = [offset isKindOfClass:[NSNumber class]] ? [offset integerValue] : 0;
            // Same link form the rest of MaxTubePlus uses to open videos in the app.
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"youtube://www.youtube.com/watch?v=%@%@", watchID, seconds > 0 ? [NSString stringWithFormat:@"&t=%lds", (long)seconds] : @""]];
            if (url) [display addAttribute:NSLinkAttributeName value:url range:range];
            // Timestamps link to the video itself and must stay readable as times.
            if (![watchID isEqualToString:details.videoID])
                [expanded insertString:[@" https://www.youtube.com/watch?v=" stringByAppendingString:watchID] atIndex:NSMaxRange(range)];
        }
    }
    details.descriptionText = display;
    details.expandedDescription = expanded;
}

static MTPVideoDetails *ParseDetails(NSDictionary *json, NSString *videoID) {
    NSMutableArray *found = [NSMutableArray array];
    Collect(json[@"contents"], @"videoPrimaryInfoRenderer", found, 0);
    NSDictionary *primary = found.firstObject;
    [found removeAllObjects];
    Collect(json[@"contents"], @"videoSecondaryInfoRenderer", found, 0);
    NSDictionary *secondary = found.firstObject;
    if (!primary && !secondary) return nil;
    MTPVideoDetails *details = [MTPVideoDetails new];
    details.videoID = videoID;
    details.title = Text(primary[@"title"]);
    details.channelName = Text(Dig(secondary, @[@"owner", @"videoOwnerRenderer", @"title"]));
    NSDictionary *attributed = Dig(secondary, @[@"attributedDescription"]);
    ReadDescription([attributed isKindOfClass:[NSDictionary class]] ? attributed : @{}, details);

    [found removeAllObjects];
    Collect(json[@"engagementPanels"], @"macroMarkersListItemRenderer", found, 0);
    NSMutableOrderedSet *lines = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *marker in found) {
        NSString *time = Text(marker[@"timeDescription"]), *title = Text(marker[@"title"]);
        if (time && title) [lines addObject:[NSString stringWithFormat:@"%@ %@", time, title]];
    }
    details.chapterLines = [lines.array componentsJoinedByString:@"\n"];
    return details;
}

@implementation MTPVideoDetailsProvider {
    NSCache<NSString *, MTPVideoDetails *> *_cache;
    NSMutableDictionary<NSString *, NSMutableArray *> *_pending;
    NSURLSession *_session;
}

+ (instancetype)shared {
    static MTPVideoDetailsProvider *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _cache = [NSCache new];
        _cache.countLimit = 100;
        _pending = [NSMutableDictionary dictionary];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 20;
        _session = [NSURLSession sessionWithConfiguration:config];
    }
    return self;
}

- (void)detailsForVideoID:(NSString *)videoID completion:(void (^)(MTPVideoDetails *))completion {
    MTPVideoDetails *cached = videoID ? [_cache objectForKey:videoID] : nil;
    if (cached || !mtp_is_video_id(videoID.UTF8String)) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
        return;
    }
    @synchronized (_pending) {
        NSMutableArray *waiters = _pending[videoID];
        if (waiters) { [waiters addObject:[completion copy]]; return; }
        _pending[videoID] = [NSMutableArray arrayWithObject:[completion copy]];
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://www.youtube.com/youtubei/v1/next?prettyPrint=false"]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    NSDictionary *body = @{@"videoId": videoID, @"context": @{@"client": @{@"clientName": @"WEB", @"clientVersion": @"2.20261201.00.00", @"hl": @"en"}}};
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        id json = data && status == 200 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        MTPVideoDetails *details = [json isKindOfClass:[NSDictionary class]] ? ParseDetails(json, videoID) : nil;
        if (details) [self->_cache setObject:details forKey:videoID];
        else MTPLog(@"details: %@ failed (HTTP %ld, %@)", videoID, (long)status, error.localizedDescription ?: @"unexpected response");
        NSArray *waiters;
        @synchronized (self->_pending) {
            waiters = self->_pending[videoID];
            [self->_pending removeObjectForKey:videoID];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^waiter)(MTPVideoDetails *) in waiters) waiter(details);
        });
    }] resume];
}

@end
