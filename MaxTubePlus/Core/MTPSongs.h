// MaxTubePlus — portable song logic (plain C99, unit-tested on any host).
//  * mtp_songs_parse: finds linked songs in a video description.
//  * mtp_fp_*: audio fingerprints, used to locate a song that has no timestamp.

#ifndef MTP_SONGS_H
#define MTP_SONGS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---------------------------------------------------------------------------
// Description parsing
// ---------------------------------------------------------------------------

typedef enum {
    MTPLinkOther = 0,
    MTPLinkMusic,  // music-related but not one song: artist, album, playlist, smart link, YouTube video
    MTPLinkSong,   // a single track
} MTPLinkKind;

MTPLinkKind mtp_link_kind(const char *url, size_t length);

#define MTP_SONG_TITLE_LEN 256
#define MTP_SONG_URL_LEN 512

typedef struct {
    long start;                     // seconds, -1 when the description gives no position
    long end;                       // seconds, -1 when unknown (runs to the end of the video)
    char title[MTP_SONG_TITLE_LEN]; // UTF-8
    char url[MTP_SONG_URL_LEN];     // "" for unlinked entries of a timed tracklist
} MTPSong;

/// Finds the songs in `description` (UTF-8, full link URLs already expanded).
/// `chapters` (optional) holds the video's chapters as "m:ss title" lines; they
/// bound song ranges and place songs whose name matches a chapter.
/// Positioned songs come first, by start time. Returns the number written.
size_t mtp_songs_parse(const char *description, const char *chapters, MTPSong *out, size_t capacity);

// ---------------------------------------------------------------------------
// Audio fingerprints
// ---------------------------------------------------------------------------

#define MTP_FP_SAMPLE_RATE 8000

typedef struct {
    uint32_t hash;
    uint32_t frame;
} MTPLandmark;

typedef struct MTPFingerprinter MTPFingerprinter;

/// Streaming fingerprinter for mono float PCM at MTP_FP_SAMPLE_RATE.
MTPFingerprinter *mtp_fp_create(void);
bool mtp_fp_feed(MTPFingerprinter *fp, const float *samples, size_t count);
/// Flushes pending audio. The returned landmarks belong to `fp`.
const MTPLandmark *mtp_fp_finish(MTPFingerprinter *fp, size_t *count);
void mtp_fp_free(MTPFingerprinter *fp);

typedef struct {
    double start, end; // seconds in the video that matched the clip
    int score;         // aligned landmarks
} MTPSongMatch;

/// Finds where `clip` (mono PCM at MTP_FP_SAMPLE_RATE) plays inside `video`.
/// Returns false when no alignment is clearly better than chance.
bool mtp_fp_match(const float *clip, size_t samples,
                  const MTPLandmark *video, size_t videoCount, MTPSongMatch *match);

#ifdef __cplusplus
}
#endif

#endif
