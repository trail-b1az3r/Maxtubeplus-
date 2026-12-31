// Host-side unit tests for MaxTubePlus/Core. Run with Tests/run_tests.sh.
// These run on Linux/macOS without iOS frameworks; they test logic only, not
// in-app behaviour (that requires a device, see docs/TESTING.md).

#include "../MaxTubePlus/Core/MTPCore.h"
#include "../MaxTubePlus/Core/MTPSongs.h"
#include <math.h>
#include <stdlib.h>

#include <stdio.h>
#include <string.h>

static int failures = 0;
static int checks = 0;

#define CHECK(cond) do { checks++; if (!(cond)) { failures++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); } } while (0)

static void test_versions(void) {
    CHECK(mtp_version_compare("21.47.6", "21.47.6") == 0);
    CHECK(mtp_version_compare("21.47.6", "21.48") < 0);
    CHECK(mtp_version_compare("21.43", "21.42.10") > 0);
    CHECK(mtp_version_compare("21.42", "21.42.0") == 0);
    CHECK(mtp_compat_level("21.47.6", "21.47.6", "21.30.0") == MTPCompatVerified);
    CHECK(mtp_compat_level("21.51.1", "21.47.6", "21.30.0") == MTPCompatSameMajor);
    CHECK(mtp_compat_level("20.21.6", "21.47.6", "21.30.0") == MTPCompatUnsupported);
    CHECK(mtp_compat_level("22.01.1", "21.47.6", "21.30.0") == MTPCompatUnsupported);
    CHECK(mtp_compat_level("", "21.47.6", "21.30.0") == MTPCompatUnknown);
    CHECK(mtp_compat_level(NULL, "21.47.6", "21.30.0") == MTPCompatUnknown);
}

static void test_parsing(void) {
    CHECK(mtp_parse_duration("12:34") == 754);
    CHECK(mtp_parse_duration("1:02:03") == 3723);
    CHECK(mtp_parse_duration("0:59") == 59);
    CHECK(mtp_parse_duration("LIVE") == -1);
    CHECK(mtp_parse_duration("12") == -1);
    CHECK(mtp_parse_duration("1:75") == -1);
    CHECK(mtp_parse_count("1.2K") == 1200);
    CHECK(mtp_parse_count("3M likes") == 3000000);
    CHECK(mtp_parse_count("12,345") == 12345);
    CHECK(mtp_parse_count("1.5B") == 1500000000LL);
    CHECK(mtp_parse_count("987 likes") == 987);
    CHECK(mtp_parse_count("no likes") == -1);
    CHECK(mtp_parse_relative_age("3 days ago") == 3 * 86400);
    CHECK(mtp_parse_relative_age("Streamed 2 weeks ago") == 2 * 604800);
    CHECK(mtp_parse_relative_age("1 year ago") == 31557600);
    CHECK(mtp_parse_relative_age("5 minutes ago") == 300);
    CHECK(mtp_parse_relative_age("yesterday") == -1);
    CHECK(mtp_is_video_id("dQw4w9WgXcQ"));
    CHECK(!mtp_is_video_id("dQw4w9WgXc"));
    CHECK(mtp_is_channel_id("UCuAXFkgsw1L7xaCfnd5JJOw", 24));
    CHECK(!mtp_is_channel_id("UCuAXFkgsw1L7xaCfnd5JJO", 23));
}

static int scanned;
static char lastID[25];
static void on_id(const char *id, void *ctx) { (void)ctx; scanned++; strcpy(lastID, id); }

static void test_scan(void) {
    const char *blob = "browseId: \"UCuAXFkgsw1L7xaCfnd5JJOw\" foo XUCuAXFkgsw1L7xaCfnd5JJOw UC_x5XG1OV2P6uZZ5FSM9Ttw";
    scanned = 0;
    size_t n = mtp_scan_channel_ids(blob, strlen(blob), on_id, NULL);
    CHECK(n == 2);
    CHECK(scanned == 2);
    CHECK(strcmp(lastID, "UC_x5XG1OV2P6uZZ5FSM9Ttw") == 0);
}

static void test_filters(void) {
    MTPSearchFilter f;
    mtp_filter_reset(&f);
    CHECK(!mtp_filter_is_active(&f));
    MTPVideoFacts v = { .durationSeconds = 600, .likes = 5000, .ageSeconds = 86400 * 3 };
    CHECK(mtp_filter_evaluate(&f, &v, 1700000000) == MTPFilterPass);

    f.minDurationSeconds = 240;
    f.maxDurationSeconds = 1200;
    f.minLikes = 1000;
    f.maxAgeSeconds = 86400 * 7;
    CHECK(mtp_filter_active_count(&f) == 4);
    CHECK(mtp_filter_evaluate(&f, &v, 1700000000) == MTPFilterPass);

    MTPVideoFacts shortVid = v; shortVid.durationSeconds = 60;
    CHECK(mtp_filter_evaluate(&f, &shortVid, 1700000000) == MTPFilterRejectDurationShort);
    MTPVideoFacts longVid = v; longVid.durationSeconds = 4000;
    CHECK(mtp_filter_evaluate(&f, &longVid, 1700000000) == MTPFilterRejectDurationLong);
    MTPVideoFacts fewLikes = v; fewLikes.likes = 10;
    CHECK(mtp_filter_evaluate(&f, &fewLikes, 1700000000) == MTPFilterRejectLikes);
    MTPVideoFacts old = v; old.ageSeconds = 86400 * 30;
    CHECK(mtp_filter_evaluate(&f, &old, 1700000000) == MTPFilterRejectAge);
    MTPVideoFacts unknownLikes = v; unknownLikes.likes = -1;
    CHECK(mtp_filter_evaluate(&f, &unknownLikes, 1700000000) == MTPFilterUnknown);

    // Individual removal keeps others.
    f.minLikes = -1;
    CHECK(mtp_filter_active_count(&f) == 3);
    CHECK(mtp_filter_evaluate(&f, &fewLikes, 1700000000) == MTPFilterPass);

    // Upload window.
    mtp_filter_reset(&f);
    f.uploadedAfterUnix = 1700000000 - 86400 * 5;
    CHECK(mtp_filter_evaluate(&f, &v, 1700000000) == MTPFilterPass);
    CHECK(mtp_filter_evaluate(&f, &old, 1700000000) == MTPFilterRejectUploadWindow);
}

static void test_sort(void) {
    MTPSortKey keys[4] = {{0, 500}, {1, -1}, {2, 100}, {3, 500}};
    mtp_sort_keys(keys, 4, MTPSortRecency);
    CHECK(keys[0].originalIndex == 2);
    CHECK(keys[1].originalIndex == 0);
    CHECK(keys[2].originalIndex == 3);
    CHECK(keys[3].originalIndex == 1);
    mtp_sort_keys(keys, 4, MTPSortRelevance);
    for (size_t i = 0; i < 4; i++) CHECK(keys[i].originalIndex == i);
}

static void test_suppression(void) {
    MTPSuppressionPolicy p = { .threshold = 1, .windowSeconds = 0, .autoSuppress = true };
    MTPCreatorRecord r = {0};
    // Threshold 1 must be clamped: one interaction never suppresses.
    CHECK(!mtp_record_negative_feedback(&r, &p, 100));
    CHECK(!r.suppressed);
    CHECK(mtp_record_negative_feedback(&r, &p, 200));
    CHECK(r.suppressed);

    mtp_restore_creator(&r);
    CHECK(!r.suppressed && r.negativeCount == 0 && r.restoredByUser);

    p.threshold = 3;
    p.windowSeconds = 1000;
    MTPCreatorRecord d = {0};
    CHECK(!mtp_record_negative_feedback(&d, &p, 0));
    CHECK(!mtp_record_negative_feedback(&d, &p, 500));
    // Gap larger than window resets the streak.
    CHECK(!mtp_record_negative_feedback(&d, &p, 5000));
    CHECK(d.negativeCount == 1);
    CHECK(!mtp_record_negative_feedback(&d, &p, 5100));
    CHECK(mtp_record_negative_feedback(&d, &p, 5200));

    MTPSuppressionPolicy off = { .threshold = 2, .windowSeconds = 0, .autoSuppress = false };
    MTPCreatorRecord o = {0};
    for (int i = 0; i < 10; i++) CHECK(!mtp_record_negative_feedback(&o, &off, i));
    CHECK(!o.suppressed && o.negativeCount == 10);

    CHECK(mtp_surface_allows_suppression(MTPSurfaceHome));
    CHECK(mtp_surface_allows_suppression(MTPSurfaceShorts));
    CHECK(!mtp_surface_allows_suppression(MTPSurfaceSearch));
    CHECK(!mtp_surface_allows_suppression(MTPSurfaceChannelSearch));
    CHECK(!mtp_surface_allows_suppression(MTPSurfaceChannelPage));
    CHECK(mtp_clamp_threshold(0) == 2 && mtp_clamp_threshold(100) == 20);
}

static void test_dearrow(void) {
    char t1[] = "  >iPhone 16   review: is it  worth it? ";
    mtp_dearrow_clean_title(t1);
    CHECK(strcmp(t1, "iPhone 16 review: is it worth it?") == 0);
    char t2[] = "a > b";
    mtp_dearrow_clean_title(t2);
    CHECK(strcmp(t2, "a > b") == 0);
    CHECK(mtp_fnv1a("abc") == mtp_fnv1a("abc"));
    CHECK(mtp_fnv1a("abc") != mtp_fnv1a("abd"));
}

static void list(MTPTabList *l, const char **ids, size_t n) {
    mtp_tabs_init(l);
    for (size_t i = 0; i < n; i++) mtp_tabs_append(l, ids[i]);
}

static void test_tabs(void) {
    MTPTabList present, order, hidden, inject, result;
    // Floating-menu redesign: server dropped FEsubscriptions.
    const char *server[] = {"FEwhat_to_watch", "FEshorts", "FEuploads", "FElibrary"};
    list(&present, server, 4);
    const char *userOrder[] = {"FEwhat_to_watch", "FEsubscriptions", "FEshorts", "FElibrary"};
    list(&order, userOrder, 4);
    const char *h[] = {"FEuploads"};
    list(&hidden, h, 1);
    const char *inj[] = {"FEsubscriptions"};
    list(&inject, inj, 1);

    mtp_tabs_arrange(&present, &order, &hidden, &inject, &result);
    CHECK(result.count == 4);
    CHECK(strcmp(result.identifiers[0], "FEwhat_to_watch") == 0);
    CHECK(strcmp(result.identifiers[1], "FEsubscriptions") == 0);
    CHECK(strcmp(result.identifiers[2], "FEshorts") == 0);
    CHECK(strcmp(result.identifiers[3], "FElibrary") == 0);

    // Hiding subscriptions keeps it out even though it is injectable.
    mtp_tabs_append(&hidden, "FEsubscriptions");
    mtp_tabs_arrange(&present, &order, &hidden, &inject, &result);
    CHECK(mtp_tabs_index_of(&result, "FEsubscriptions") < 0);

    // Hiding everything leaves the first server tab.
    MTPTabList all;
    list(&all, server, 4);
    mtp_tabs_arrange(&present, NULL, &all, NULL, &result);
    CHECK(result.count == 1 && strcmp(result.identifiers[0], "FEwhat_to_watch") == 0);

    // No duplicates; unknown tabs without injection are dropped.
    const char *weird[] = {"FEshorts", "FEshorts", "FEnot_real"};
    list(&order, weird, 3);
    mtp_tabs_arrange(&present, &order, NULL, NULL, &result);
    CHECK(result.count == 4);
    CHECK(strcmp(result.identifiers[0], "FEshorts") == 0);
    CHECK(mtp_tabs_index_of(&result, "FEnot_real") < 0);

    CHECK(mtp_tabs_remove(&present, "FEshorts"));
    CHECK(present.count == 3 && mtp_tabs_index_of(&present, "FEshorts") < 0);
}

static void test_downloads(void) {
    CHECK(mtp_retry_delay(0, 2, 60) == 2);
    CHECK(mtp_retry_delay(3, 2, 60) == 16);
    CHECK(mtp_retry_delay(10, 2, 60) == 60);
    int heights[] = {360, 720, 1080, 0, 0};
    bool audio[] = {false, false, false, true, true};
    long bitrates[] = {500, 1500, 3000, 128, 160};
    CHECK(mtp_pick_format(heights, audio, bitrates, 5, 720, false) == 1);
    CHECK(mtp_pick_format(heights, audio, bitrates, 5, 0, false) == 2);
    CHECK(mtp_pick_format(heights, audio, bitrates, 5, 144, false) == 0);
    CHECK(mtp_pick_format(heights, audio, bitrates, 5, 0, true) == 4);
}

static int vidCount;
static char vids[4][12];
static void on_vid(const char *id, void *ctx) { (void)ctx; if (vidCount < 4) strcpy(vids[vidCount], id); vidCount++; }

static void test_protobuf(void) {
    const char blob[] = "\x0a\x30https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg?x\x12\x05Hello"
                        "https://i.ytimg.com/vi_webp/abcdefghijk/mq.webp https://i.ytimg.com/vi/dQw4w9WgXcQ/0.jpg /vi/short/";
    vidCount = 0;
    size_t n = mtp_scan_thumbnail_video_ids((const uint8_t *)blob, sizeof(blob) - 1, on_vid, NULL);
    CHECK(n == 2 && vidCount == 2);
    CHECK(strcmp(vids[0], "dQw4w9WgXcQ") == 0);
    CHECK(strcmp(vids[1], "abcdefghijk") == 0);

    const uint8_t pb[] = {0x0a, 0x03, 'f', 'o', 'o', 0x12, 0x07, 'M', 'r', 'B', 'e', 'a', 's', 't', 0x1a, 0x09, 'M', 'r', 'B', 'e', 'a', 's', 't', 'X', 'Y'};
    CHECK(mtp_pb_contains_string_field(pb, sizeof(pb), "MrBeast", 7));
    CHECK(mtp_pb_contains_string_field(pb, sizeof(pb), "foo", 3));
    CHECK(!mtp_pb_contains_string_field(pb, sizeof(pb), "MrBeastX", 8));
    CHECK(!mtp_pb_contains_string_field(pb, sizeof(pb), "Beast", 5));

    uint8_t out[16];
    // Known YouTube values: "EgIQAQ==" (videos), "CAI=" (sort by upload date).
    size_t len = mtp_search_params_encode(true, MTPUploadAny, MTPDurationAny, out, sizeof(out));
    CHECK(len == 2 && out[0] == 0x08 && out[1] == 0x02);
    len = mtp_search_params_encode(false, MTPUploadWeek, MTPDurationMedium, out, sizeof(out));
    const uint8_t expect[] = {0x12, 0x06, 0x08, 0x03, 0x10, 0x01, 0x18, 0x03};
    CHECK(len == sizeof(expect) && memcmp(out, expect, len) == 0);
    CHECK(mtp_search_params_encode(false, MTPUploadAny, MTPDurationAny, out, sizeof(out)) == 0);
    CHECK(mtp_upload_code_for_age(3 * 86400) == MTPUploadWeek);
    CHECK(mtp_upload_code_for_age(-1) == MTPUploadAny);
    CHECK(mtp_duration_code_for_range(300, 900) == MTPDurationMedium);
    CHECK(mtp_duration_code_for_range(1500, -1) == MTPDurationLong);
    CHECK(mtp_duration_code_for_range(-1, 120) == MTPDurationShort);
    CHECK(mtp_duration_code_for_range(60, 900) == MTPDurationAny);
}

static void test_text_matching(void) {
    const char *t = "Learn SwiftUI basics #iOSDev with @AppleDev. channel";
    const uint8_t *b = (const uint8_t *)t;
    size_t n = strlen(t);
    CHECK(mtp_ci_contains(b, n, "swiftui", 7));
    CHECK(!mtp_ci_contains(b, n, "kotlin", 6));
    CHECK(mtp_ci_contains_token(b, n, "@appledev", 9));
    CHECK(!mtp_ci_contains_token(b, n, "@apple", 6));       // continues with a word char
    CHECK(mtp_ci_contains_token(b, n, "#iosdev", 7));
    CHECK(mtp_text_contains(b, n, "SwiftUi basiks", 14, 2, false)); // one typo
    CHECK(mtp_text_contains(b, n, "swfitui", 7, 1, false));         // swapped letters = 1 edit
    CHECK(mtp_text_contains(b, n, "basisc", 6, 1, false));
    CHECK(!mtp_text_contains(b, n, "swfitui", 7, 0, false));
    CHECK(!mtp_text_contains(b, n, "photoshop", 9, 2, false));
    // Case and spelling are separate: each can be on without the other.
    CHECK(mtp_text_contains(b, n, "swiftui", 7, 0, false));   // exact spelling, any case
    CHECK(!mtp_text_contains(b, n, "swiftui", 7, 0, true));   // both strict
    CHECK(mtp_text_contains(b, n, "SwiftUI", 7, 0, true));
    CHECK(mtp_text_contains(b, n, "SwfitUI", 7, 1, true));    // match case, typo allowed
    CHECK(!mtp_text_contains(b, n, "swfitui", 7, 1, true));   // typo allowed, wrong case
    CHECK(mtp_text_contains(b, n, "wSift", 5, 1, true) && !mtp_text_contains(b, n, "WSIFT", 5, 1, true));
    // Wrong case is not a typo, also when only one letter differs or could be dropped.
    CHECK(!mtp_text_contains((const uint8_t *)"Python tips", 11, "python", 6, 1, true));
    CHECK(!mtp_text_contains((const uint8_t *)"JavaScript tips", 15, "javaScript", 10, 2, true));
    CHECK(mtp_text_contains((const uint8_t *)"python, Python tips", 19, "Python", 6, 1, true));
    CHECK(mtp_text_contains((const uint8_t *)"Pyhton tips", 11, "Python", 6, 1, true));
    CHECK(!mtp_text_contains(b, n, "", 0, 2, true) && !mtp_text_contains(NULL, 0, "a", 1, 0, true));
    CHECK(mtp_fuzzy_budget(3) == 0 && mtp_fuzzy_budget(6) == 1 && mtp_fuzzy_budget(12) == 2);
    const uint8_t pb[] = {0x12, 0x07, 'M', 'r', 'B', 'e', 'a', 's', 't'};
    CHECK(mtp_pb_contains_string_field_ci(pb, sizeof(pb), "mrbeast", 7));
    CHECK(!mtp_pb_contains_string_field(pb, sizeof(pb), "mrbeast", 7));
}

static void test_settings_group(void) {
    const unsigned long plain[] = {1, 2, 3}, ygs[] = {MTP_GROUP_TWEAKS, 1, 2};
    const unsigned long sections[] = {0x6d74696e, MTP_GROUP_MAXTUBE_EXTRAS, 0x6d747071, MTP_GROUP_TWEAKS, 1};
    const unsigned long renumbered[] = {7, 8};
    CHECK(mtp_settings_group(plain, 3, false) == 1);
    CHECK(mtp_settings_group(ygs, 3, true) == 0);                 // YouGroupSettings lists it
    CHECK(mtp_settings_group(ygs, 3, false) == MTP_GROUP_TWEAKS); // its list was only a copy
    // MaxTubeSections hands out copies of the list, so the group must be used either way.
    CHECK(mtp_settings_group(sections, 5, false) == MTP_GROUP_MAXTUBE_EXTRAS);
    CHECK(mtp_settings_group(sections, 5, true) == MTP_GROUP_MAXTUBE_EXTRAS);
    CHECK(mtp_settings_group(renumbered, 2, false) == 7);
    CHECK(mtp_settings_group(NULL, 0, false) == 1);
}

static void test_flexible_dates(void) {
    long long now = 1700000000;
    MTPSearchFilter f;
    mtp_filter_reset(&f);
    f.maxAgeSeconds = 7 * 86400;            // "this week"
    MTPVideoFacts eightDays = {.durationSeconds = 100, .likes = -1, .ageSeconds = 8 * 86400};
    CHECK(mtp_filter_evaluate(&f, &eightDays, now) == MTPFilterRejectAge);
    f.flexibleDates = true;                 // margin = max(1.75 days, 1 day)
    CHECK(mtp_filter_evaluate(&f, &eightDays, now) == MTPFilterPass);
    MTPVideoFacts month = {.durationSeconds = 100, .likes = -1, .ageSeconds = 30 * 86400};
    CHECK(mtp_filter_evaluate(&f, &month, now) == MTPFilterRejectAge);

    mtp_filter_reset(&f);
    f.uploadedAfterUnix = now - 60 * 86400; // after ~2 months ago
    MTPVideoFacts seventy = {.durationSeconds = 100, .likes = -1, .ageSeconds = 70 * 86400};
    CHECK(mtp_filter_evaluate(&f, &seventy, now) == MTPFilterRejectUploadWindow);
    f.flexibleDates = true;                 // margin = 15 days
    CHECK(mtp_filter_evaluate(&f, &seventy, now) == MTPFilterPass);
    MTPVideoFacts year = {.durationSeconds = 100, .likes = -1, .ageSeconds = 365 * 86400};
    CHECK(mtp_filter_evaluate(&f, &year, now) == MTPFilterRejectUploadWindow);
}

static size_t parse_songs(const char *description, const char *chapters, MTPSong *out) {
    memset(out, 0, 16 * sizeof(MTPSong));
    return mtp_songs_parse(description, chapters, out, 16);
}

#define KIND(url) mtp_link_kind(url, strlen(url))

static void test_song_links(void) {
    CHECK(KIND("https://open.spotify.com/track/4PTG3Z6ehGkBFwjybzWkR8?si=x") == MTPLinkSong);
    CHECK(KIND("https://open.spotify.com/intl-es/track/7G9NI66wRPAuN8d3q5GnvB") == MTPLinkSong);
    CHECK(KIND("https://open.spotify.com/artist/1ETpo") == MTPLinkMusic);
    CHECK(KIND("https://music.apple.com/us/album/faded/1196294554?i=1196294581") == MTPLinkSong);
    CHECK(KIND("https://music.apple.com/us/album/faded/1196294554") == MTPLinkMusic);
    CHECK(KIND("https://soundcloud.com/artist/song?in=x/y") == MTPLinkSong);
    CHECK(KIND("https://soundcloud.com/artist") == MTPLinkMusic);
    CHECK(KIND("https://soundcloud.com/artist/sets/album") == MTPLinkMusic);
    CHECK(KIND("https://artist.bandcamp.com/track/song") == MTPLinkSong);
    CHECK(KIND("https://youtu.be/dQw4w9WgXcQ") == MTPLinkMusic);
    CHECK(KIND("https://www.instagram.com/someone") == MTPLinkOther);
    CHECK(KIND("https://notopen.spotify.com.evil.example/track/1") == MTPLinkOther);
}

static void test_songs(void) {
    MTPSong s[16];
    // Timestamp and link on one line; plain chapters end a song but are not songs.
    CHECK(parse_songs("0:00 Intro\n1:05 Alan Walker - Faded https://open.spotify.com/track/abc\n4:30 Talking\n"
                      "[1:02:03] Tobu – Hope | https://ncs.io/Hope", NULL, s) == 2);
    CHECK(s[0].start == 65 && s[0].end == 270 && strcmp(s[0].title, "Alan Walker - Faded") == 0);
    CHECK(strcmp(s[0].url, "https://open.spotify.com/track/abc") == 0);
    CHECK(s[1].start == 3723 && s[1].end == -1 && strcmp(s[1].title, "Tobu \xE2\x80\x93 Hope") == 0);
    // Explicit range, link on the next line.
    CHECK(parse_songs("1:00 - 2:30 Jinsang - Affection\nhttps://soundcloud.com/jinsang/affection", NULL, s) == 1);
    CHECK(s[0].start == 60 && s[0].end == 150 && s[0].url[0]);
    // No timestamps: still found, position unknown. A second link is not a second song.
    CHECK(parse_songs("Song: Lensko - Cetus\nSpotify: https://open.spotify.com/track/x\nApple Music: https://music.apple.com/us/album/c/1?i=2", NULL, s) == 1);
    CHECK(s[0].start == -1 && strcmp(s[0].title, "Lensko - Cetus") == 0);
    // A credit line followed by the artist's page.
    CHECK(parse_songs("Music: Roa - Fresh Time\n/ roamusic\nhttps://open.spotify.com/artist/1ETpo", NULL, s) == 1);
    CHECK(strcmp(s[0].title, "Roa - Fresh Time") == 0);
    // Placed by a chapter of the same name.
    CHECK(parse_songs("Tobu - Hope [NCS Release] https://open.spotify.com/track/x", "0:00 Start\n2:10 Hope\n3:00 End", s) == 1);
    CHECK(s[0].start == 130 && s[0].end == 180);
    // Tracklist heading.
    CHECK(parse_songs("Tracklist:\n0:00 A - One\n3:20 B - Two", NULL, s) == 2);
    CHECK(s[0].end == 200 && s[1].end == -1);
    // Not songs.
    CHECK(parse_songs("0:00 Intro\n0:45 The Big Mistake\nArtlist - https://artlist.io/\nInstagram: https://instagram.com/x\n"
                      "Listen to our playlist https://open.spotify.com/playlist/1", "0:00 Intro", s) == 0);
    // "Music:" with a link names a page, not the chapters below it (from a real video).
    CHECK(parse_songs("Music: https://pastebin.com/7xPuWuJA\n\nIntro 0:00\nThe Rabbit Hole Begins 0:48\nCharacter Videos 4:56\n"
                      "YouTube 27:20\nMusic 31:45\nChuck 33:31", "0:00 Intro\n0:48 The Rabbit Hole Begins", s) == 0);
    CHECK(parse_songs("Music: https://pastebin.com/x\nIntro 0:00\nReligion 10:01", NULL, s) == 0);
    CHECK(parse_songs("My music: https://example.com\n0:00 Intro\n1:00 Religion", NULL, s) == 0);
    CHECK(parse_songs("Music from Artlist\n\n0:00 Intro\n1:00 Religion", NULL, s) == 0);
    // Songs listed without times, then the chapters.
    CHECK(parse_songs("Music:\nTobu - Hope\nLensko - Cetus\n\n0:00 Intro\n1:00 Religion", NULL, s) == 0);
    CHECK(parse_songs("Songs used:\nTobu - Hope\n\n0:00 Intro\n1:00 Religion", NULL, s) == 0);
    // Still songs: timed lists under a heading, with or without gaps.
    CHECK(parse_songs("Music:\n\n0:00 A - One\n\n3:20 B - Two", NULL, s) == 2);
    CHECK(parse_songs("Songs\n\n0:00 One\n3:20 Two", NULL, s) == 2);
    CHECK(parse_songs("Tracklist: https://example.com/list\n0:00 One\n3:20 Two", NULL, s) == 2);
    CHECK(parse_songs("Music: https://pastebin.com/x\n0:00 Intro\n1:05 Tobu - Hope https://open.spotify.com/track/a\n4:30 End", NULL, s) == 1);
    CHECK(parse_songs("", "", s) == 0);
    CHECK(mtp_songs_parse(NULL, NULL, s, 16) == 0);
    CHECK(mtp_songs_parse("Tracklist:\n0:00 A - One\n3:20 B - Two", NULL, s, 1) == 1);
}

static void test_song_lists(void) {
    char url[64];
#define LINK(text) (mtp_song_list_link(text, url, sizeof(url)) ? url : "")
    CHECK(strcmp(LINK("Hello\n\nMusic: https://pastebin.com/7xPuWuJA\n\nIntro 0:00"), "https://pastebin.com/raw/7xPuWuJA") == 0);
    CHECK(strcmp(LINK("Songs used:\n\nhttps://www.pastebin.com/raw/7xPuWuJA."), "https://pastebin.com/raw/7xPuWuJA") == 0);
    CHECK(LINK("My settings: https://pastebin.com/7xPuWuJA")[0] == 0);
    CHECK(LINK("Music: Tobu\nMy settings:\nhttps://pastebin.com/7xPuWuJA")[0] == 0);
    CHECK(LINK("Music: https://pastebin.com/u/someone")[0] == 0);
    CHECK(LINK("Music: https://pastebin.com.evil.example/7xPuWuJA")[0] == 0);
    CHECK(LINK("Music: https://example.com/7xPuWuJA")[0] == 0);
    CHECK(!mtp_song_list_link(NULL, url, sizeof(url)) && !mtp_song_list_link("Music: https://pastebin.com/7xPuWuJA", url, 8));

    // Grouped by chapter, with names that differ a little.
    MTPSong s[16];
    const char *description = "Intro 0:00\nMONEY 18:35\nAnimation 28:44\nMusic 31:45\nChuck 33:31\nThe Big Conclusion 34:23";
    const char *list = "Intro)\r\nKiller7 - Menu 2\r\n\r\nMoney)\r\nHalf Life - Drums Riffs\r\n\r\nAnimations)\r\nMGS1 - Cavern\r\n"
                       "Endless Ocean - Nineball Island (Day)\r\n\r\nMusic)\r\nFallout - Desert Wind\r\n\r\nChuck Norris)\r\nInitial D - Admiration\r\n\r\n"
                       "Conclusion)\r\nRadix - Yendi\r\n\r\nBonus)\r\nA - One";
    CHECK(mtp_song_list_parse(list, description, NULL, s, 16) == 8);
    CHECK(s[0].start == -1 && s[0].chapterStart == 0 && s[0].chapterEnd == 1115 && strcmp(s[0].title, "Killer7 - Menu 2") == 0);
    CHECK(s[1].chapterStart == 1115 && strcmp(s[1].chapter, "MONEY") == 0);
    CHECK(s[2].chapterStart == 1724 && s[3].chapterStart == 1724 && strcmp(s[3].title, "Endless Ocean - Nineball Island (Day)") == 0);
    CHECK(s[4].chapterStart == 1905 && s[5].chapterStart == 2011);
    CHECK(s[6].chapterStart == 2063 && s[6].chapterEnd == -1);
    CHECK(s[7].chapterStart == -1 && s[7].chapter[0] == 0); // no such chapter
    // The video's own chapters come first; a limit is kept.
    CHECK(mtp_song_list_parse(list, description, "0:00 Intro\n5:00 Money", s, 2) == 2 && s[1].chapterStart == 300);
    // With times, without headings, and text that isn't a list.
    CHECK(mtp_song_list_parse("0:10 A - One\n1:20 B - Two", description, NULL, s, 16) == 2 && s[0].start == 10 && s[0].end == 80 && s[0].chapterStart == -1);
    CHECK(mtp_song_list_parse("1. A - One\n2. B - Two https://open.spotify.com/track/x", NULL, NULL, s, 16) == 2);
    CHECK(strcmp(s[0].title, "A - One") == 0 && strcmp(s[1].title, "B - Two") == 0 && s[1].url[0]);
    CHECK(mtp_song_list_parse("Just some notes\nwithout songs", description, NULL, s, 16) == 0);
    CHECK(mtp_song_list_parse("", NULL, NULL, s, 16) == 0 && mtp_song_list_parse(NULL, NULL, NULL, s, 16) == 0);
}

/// A deterministic "song": a new random chord every eighth of a second.
static void render_song(float *out, size_t count, unsigned seed, float gain) {
    float phase[4] = {0}, frequency[4] = {0};
    for (size_t i = 0; i < count; i++) {
        if (i % 1000 == 0) for (int v = 0; v < 4; v++) {
            seed = seed * 1103515245u + 12345u;
            frequency[v] = 200.0f + (float)((seed >> 16) % 3000);
        }
        for (int v = 0; v < 4; v++) {
            phase[v] += 6.2831853f * frequency[v] / MTP_FP_SAMPLE_RATE;
            if (phase[v] > 6.2831853f) phase[v] -= 6.2831853f;
            out[i] += gain * sinf(phase[v]);
        }
    }
}

static void test_fingerprints(void) {
    const size_t rate = MTP_FP_SAMPLE_RATE, videoLength = 120 * rate, clipLength = 30 * rate;
    float *video = calloc(videoLength, sizeof(float)), *clip = calloc(clipLength, sizeof(float)), *other = calloc(clipLength, sizeof(float));
    CHECK(video && clip && other);
    render_song(clip, clipLength, 7, 0.1f);
    render_song(other, clipLength, 99, 0.1f);
    render_song(video, videoLength, 1234, 0.1f);                                       // something louder on top
    for (size_t i = 0; i < 15 * rate; i++) video[50 * rate + 123 + i] += 0.6f * clip[5 * rate + i]; // clip 0:05-0:20 at 0:50

    MTPFingerprinter *fp = mtp_fp_create();
    size_t count = 0;
    bool fed = true;
    for (size_t i = 0; i < videoLength; i += 777) fed = mtp_fp_feed(fp, video + i, videoLength - i < 777 ? videoLength - i : 777) && fed;
    CHECK(fed);
    const MTPLandmark *landmarks = mtp_fp_finish(fp, &count);
    CHECK(count > 1000);
    MTPSongMatch match = {0};
    CHECK(mtp_fp_match(clip, clipLength, landmarks, count, &match));
    CHECK(match.start > 48.5 && match.start < 52 && match.end > 62 && match.end < 66);
    CHECK(mtp_fp_match_between(clip, clipLength, landmarks, count, 40, 80, &match) && match.start > 48.5 && match.start < 52);
    CHECK(mtp_fp_match_between(clip, clipLength, landmarks, count, 40, -1, &match));
    CHECK(!mtp_fp_match_between(clip, clipLength, landmarks, count, 70, 120, &match));
    CHECK(!mtp_fp_match(other, clipLength, landmarks, count, &match));
    CHECK(!mtp_fp_match(clip, 0, landmarks, count, &match));
    CHECK(!mtp_fp_match(clip, clipLength, landmarks, 0, &match));
    mtp_fp_free(fp);

    // Silence has no landmarks.
    memset(video, 0, videoLength * sizeof(float));
    fp = mtp_fp_create();
    CHECK(mtp_fp_feed(fp, video, videoLength));
    mtp_fp_finish(fp, &count);
    CHECK(count == 0);
    mtp_fp_free(fp);
    free(video); free(clip); free(other);
}

int main(void) {
    test_song_links();
    test_songs();
    test_song_lists();
    test_fingerprints();
    test_text_matching();
    test_settings_group();
    test_flexible_dates();
    test_protobuf();
    test_versions();
    test_parsing();
    test_scan();
    test_filters();
    test_sort();
    test_suppression();
    test_dearrow();
    test_tabs();
    test_downloads();
    printf("%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
