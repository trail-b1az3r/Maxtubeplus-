#include "MTPSongs.h"

#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---------------------------------------------------------------------------
// Links
// ---------------------------------------------------------------------------

static bool ci_prefix(const char *text, size_t length, const char *prefix) {
    size_t n = strlen(prefix);
    if (length < n) return false;
    for (size_t i = 0; i < n; i++)
        if (tolower((unsigned char)text[i]) != tolower((unsigned char)prefix[i])) return false;
    return true;
}

static bool ci_find(const char *text, size_t length, const char *needle) {
    size_t n = strlen(needle);
    for (size_t i = 0; i + n <= length; i++) if (ci_prefix(text + i, length - i, needle)) return true;
    return false;
}

static bool host_is(const char *host, size_t length, const char *domain) {
    size_t n = strlen(domain);
    if (length < n || !ci_prefix(host + length - n, n, domain)) return false;
    return length == n || host[length - n - 1] == '.';
}

/// Number of non-empty path components.
static int path_depth(const char *path, size_t length) {
    int depth = 0;
    bool inside = false;
    for (size_t i = 0; i < length && path[i] != '?' && path[i] != '#'; i++) {
        if (path[i] == '/') inside = false;
        else if (!inside) { inside = true; depth++; }
    }
    return depth;
}

MTPLinkKind mtp_link_kind(const char *url, size_t length) {
    if (!url) return MTPLinkOther;
    if (ci_prefix(url, length, "https://")) { url += 8; length -= 8; }
    else if (ci_prefix(url, length, "http://")) { url += 7; length -= 7; }
    size_t hostLength = 0;
    while (hostLength < length && !strchr("/?#", url[hostLength])) hostLength++;
    const char *path = url + hostLength;
    size_t pathLength = length - hostLength;

    if (host_is(url, hostLength, "open.spotify.com")) return ci_find(path, pathLength, "/track/") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "music.apple.com") || host_is(url, hostLength, "itunes.apple.com"))
        return ci_find(path, pathLength, "/song/") || ci_find(path, pathLength, "?i=") || ci_find(path, pathLength, "&i=") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "on.soundcloud.com")) return MTPLinkSong;
    if (host_is(url, hostLength, "soundcloud.com"))
        return path_depth(path, pathLength) == 2 && !ci_find(path, pathLength, "/sets") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "bandcamp.com") || host_is(url, hostLength, "deezer.com") || host_is(url, hostLength, "tidal.com")
        || host_is(url, hostLength, "beatport.com") || host_is(url, hostLength, "epidemicsound.com"))
        return ci_find(path, pathLength, "/track/") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "audiomack.com")) return ci_find(path, pathLength, "/song/") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "music.youtube.com")) return ci_find(path, pathLength, "/watch") ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "song.link")) return MTPLinkSong;
    if (host_is(url, hostLength, "ncs.io")) return path_depth(path, pathLength) >= 1 ? MTPLinkSong : MTPLinkMusic;
    if (host_is(url, hostLength, "youtu.be") || (host_is(url, hostLength, "youtube.com") && ci_find(path, pathLength, "/watch"))) return MTPLinkMusic;
    static const char *const smart[] = {"spotify.link", "lnk.to", "ffm.to", "fanlink.to", "fanlink.tv", "smarturl.it", "album.link",
                                        "odesli.co", "hypeddit.com", "artlist.io", "deezer.page.link", "push.fm", "orcd.co", "found.ee"};
    for (size_t i = 0; i < sizeof(smart) / sizeof(smart[0]); i++) if (host_is(url, hostLength, smart[i])) return MTPLinkMusic;
    return MTPLinkOther;
}

// ---------------------------------------------------------------------------
// Lines
// ---------------------------------------------------------------------------

typedef struct {
    long start, end;
    bool song, credit;
    int line;                 // last line that belongs to the entry
    char title[MTP_SONG_TITLE_LEN];
    char url[MTP_SONG_URL_LEN];
} Entry;

typedef struct { Entry *items; size_t count, capacity; } EntryList;

static Entry *entry_add(EntryList *list) {
    if (list->count == list->capacity) {
        size_t capacity = list->capacity ? list->capacity * 2 : 32;
        Entry *items = realloc(list->items, capacity * sizeof(Entry));
        if (!items) return NULL;
        list->items = items;
        list->capacity = capacity;
    }
    Entry *entry = &list->items[list->count++];
    memset(entry, 0, sizeof(*entry));
    entry->start = entry->end = -1;
    return entry;
}

/// Copies at most size-1 bytes without splitting a UTF-8 sequence.
static void copy_utf8(char *out, size_t size, const char *text, size_t length) {
    if (length > size - 1) {
        length = size - 1;
        while (length > 0 && ((unsigned char)text[length] & 0xC0) == 0x80) length--;
    }
    memcpy(out, text, length);
    out[length] = 0;
}

/// Parses m:ss, mm:ss or h:mm:ss at `text`. Returns bytes consumed, 0 if none.
static size_t parse_time(const char *text, size_t length, long *seconds) {
    long parts[3];
    int count = 0;
    size_t i = 0;
    while (count < 3) {
        size_t digits = 0;
        long value = 0;
        while (i < length && isdigit((unsigned char)text[i]) && digits < 4) { value = value * 10 + (text[i++] - '0'); digits++; }
        if (digits == 0 || digits > (count ? 2u : 3u) || (count && (digits != 2 || value > 59))) return 0;
        parts[count++] = value;
        if (count < 3 && i + 1 < length && text[i] == ':' && isdigit((unsigned char)text[i + 1])) i++;
        else break;
    }
    if (count < 2 || (i < length && (isalnum((unsigned char)text[i]) || text[i] == ':'))) return 0;
    *seconds = count == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : parts[0] * 60 + parts[1];
    return i;
}

/// Length of the decorative character at `text`: ASCII punctuation/space, or a
/// symbol/emoji code point. 0 for text.
static size_t decoration(const char *text, size_t length, const char *ascii) {
    if (length == 0) return 0;
    unsigned char c = (unsigned char)text[0];
    if (c < 0x80) return strchr(ascii, c) ? 1 : 0;
    size_t n = c >= 0xF0 ? 4 : (c >= 0xE0 ? 3 : 2);
    if (n > length) return length;
    uint32_t cp = n == 4 ? c & 0x07 : (n == 3 ? c & 0x0F : c & 0x1F);
    for (size_t i = 1; i < n; i++) cp = (cp << 6) | ((unsigned char)text[i] & 0x3F);
    bool symbol = cp == 0xA0 || cp == 0xB7 || cp == 0xBB || (cp >= 0x2000 && cp <= 0x206F && cp != 0x2018 && cp != 0x2019 && cp != 0x201C && cp != 0x201D)
        || (cp >= 0x2190 && cp <= 0x2BFF) || (cp >= 0xFE00 && cp <= 0xFE0F) || cp == 0x3000 || cp >= 0x1F000;
    return symbol ? n : 0;
}

static void trim(char *text, const char *leading, const char *trailing) {
    size_t length = strlen(text), start = 0, n;
    while ((n = decoration(text + start, length - start, leading)) > 0 && start < length) start += n;
    while (length > start) {
        size_t last = length - 1;
        while (last > start && ((unsigned char)text[last] & 0xC0) == 0x80) last--;
        if (decoration(text + last, length - last, trailing) == 0) break;
        length = last;
    }
    memmove(text, text + start, length - start);
    text[length - start] = 0;
}

#define LEADING " \t\r-–|:.,;/>*_~=+#)]([&"
#define TRAILING " \t\r-|:,;/>*_~=+#([&"

static bool strip_word(char *text, const char *word) {
    size_t length = strlen(text), n = strlen(word);
    if (!ci_prefix(text, length, word)) return false;
    memmove(text, text + n, length - n + 1);
    trim(text, " \t\r-|:.,;/>*_~=+#)]", TRAILING);
    return true;
}

/// Labels that only name a platform or an action are not song titles.
static bool generic_label(const char *text) {
    static const char *const words[] = {
        "spotify", "apple", "itunes", "music", "soundcloud", "youtube", "bandcamp", "deezer", "tidal", "beatport", "audiomack", "amazon",
        "listen", "stream", "streaming", "download", "buy", "link", "links", "here", "on", "it", "the", "song", "track", "full", "free",
        "to", "now", "at", "via", "and", "video", "get", "more", "platforms", "all", "official", "out", "this", "your", "my", "me", "twitter", "instagram", "website",
    };
    size_t i = 0;
    while (text[i]) {
        while (text[i] && (unsigned char)text[i] < 0x80 && !isalnum((unsigned char)text[i])) i++;
        size_t start = i;
        while (text[i] && ((unsigned char)text[i] >= 0x80 || isalnum((unsigned char)text[i]))) i++;
        if (i == start) break;
        bool known = false;
        for (size_t w = 0; w < sizeof(words) / sizeof(words[0]) && !known; w++)
            known = strlen(words[w]) == i - start && ci_prefix(text + start, i - start, words[w]);
        if (!known) return false;
    }
    return true;
}

/// `exact`: the text can only mean a list of songs ("Tracklist"), not music in general.
static bool is_music_heading(const char *text, bool *exact_match) {
    *exact_match = false;
    static const char *const exact[] = {"tracklist", "track list", "tracklisting", "song list", "music list", "setlist", "songs used", "music used", "songs in this"};
    static const char *const loose[] = {"tracks", "songs", "music", "soundtrack", "playlist"};
    size_t length = strlen(text);
    if (length == 0 || length > 60) return false;
    for (size_t i = 0; i < sizeof(exact) / sizeof(exact[0]); i++) if (ci_find(text, length, exact[i])) return *exact_match = true;
    if (length > 24) return false; // "music" in a sentence is not a heading
    for (size_t i = 0; i < sizeof(loose) / sizeof(loose[0]); i++) if (ci_find(text, length, loose[i])) return true;
    return false;
}

static bool is_other_heading(const char *raw, size_t length, const char *label) {
    while (length > 0 && isspace((unsigned char)raw[length - 1])) length--;
    if (length > 0 && raw[length - 1] == ':') return true;
    static const char *const words[] = {"timestamps", "chapters", "social", "follow", "subscribe", "gear", "equipment", "links"};
    size_t n = strlen(label);
    if (n > 40) return false;
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) if (ci_prefix(label, n, words[i])) return true;
    return false;
}

static bool has_separator(const char *text) {
    return strstr(text, " - ") || strstr(text, " \xE2\x80\x93 ") || strstr(text, " \xE2\x80\x94 ");
}

/// "Artist - Title" -> "Title" (the whole text when there is no separator).
static const char *title_part(const char *title) {
    const char *best = title, *p;
    if ((p = strstr(title, " - "))) best = p + 3;
    if ((p = strstr(title, " \xE2\x80\x93 ")) || (p = strstr(title, " \xE2\x80\x94 "))) best = p + 5;
    return best;
}

static void normalize(const char *text, char *out, size_t size) {
    size_t n = 0;
    for (; *text && n + 1 < size; text++) {
        unsigned char c = (unsigned char)*text;
        if (c == '(' || c == '[') break; // "(Official Video)", "[NCS Release]"
        if (c >= 0x80 || isalnum(c)) out[n++] = (char)tolower(c);
    }
    out[n] = 0;
}

static bool same_name(const char *a, const char *b) {
    char x[MTP_SONG_TITLE_LEN], y[MTP_SONG_TITLE_LEN];
    normalize(title_part(a), x, sizeof(x));
    normalize(title_part(b), y, sizeof(y));
    if (strlen(x) >= 2 && strcmp(x, y) == 0) return true;
    // Titles may carry the artist on one side only.
    char fullB[MTP_SONG_TITLE_LEN];
    normalize(b, fullB, sizeof(fullB));
    return strlen(x) >= 6 && strstr(fullB, x) != NULL;
}

static void parse_text(const char *text, bool chapters, EntryList *list) {
    char previous[MTP_SONG_TITLE_LEN] = "";
    int previousLine = -10, lineNumber = 0;
    bool section = false;     // below a music heading
    // Below that heading, timestamps are songs. Often they are the video's own
    // chapters instead, after a "Music: <link>" line or a list without times.
    bool timedSongs = false, gapEnds = false, sawTimed = false;
    size_t first = list->count;

    for (const char *line = text; line && *line; lineNumber++) {
        const char *newline = strchr(line, '\n');
        size_t length = newline ? (size_t)(newline - line) : strlen(line);
        long start = -1, end = -1;
        char url[MTP_SONG_URL_LEN] = "";
        MTPLinkKind kind = MTPLinkOther;
        bool hasLink = false;
        char label[MTP_SONG_TITLE_LEN * 2];
        size_t n = 0;

        for (size_t i = 0; i < length;) {
            if (ci_prefix(line + i, length - i, "http://") || ci_prefix(line + i, length - i, "https://")) {
                hasLink = true;
                size_t u = i;
                while (u < length && !isspace((unsigned char)line[u])) u++;
                size_t used = u - i;
                while (used > 0 && strchr(").,;]>\"'", line[i + used - 1])) used--;
                MTPLinkKind found = mtp_link_kind(line + i, used);
                if (found > kind && used < sizeof(url)) { kind = found; memcpy(url, line + i, used); url[used] = 0; }
                i = u;
                continue;
            }
            long seconds;
            size_t used = (i == 0 || !(isalnum((unsigned char)line[i - 1]) || line[i - 1] == ':')) ? parse_time(line + i, length - i, &seconds) : 0;
            if (used && (start < 0 || (end < 0 && n == 0))) {
                if (start < 0) start = seconds;
                else if (seconds > start) end = seconds;
                i += used;
                // Swallow the separator so "1:00 - 2:00 Name" yields a clean label.
                size_t d;
                if (n == 0) while (i < length && (d = decoration(line + i, length - i, " \t-|:.,)]")) > 0) i += d;
                continue;
            }
            if (n + 1 < sizeof(label)) label[n++] = line[i];
            i++;
        }
        label[n] = 0;
        trim(label, LEADING, TRAILING);
        // YouTube shows linked videos as "• Video title"; keep the creator's own
        // text when there is some, otherwise the video title.
        char *bullet = kind == MTPLinkOther ? NULL : strstr(label, "\xE2\x80\xA2");
        if (bullet) {
            char after[sizeof(label)];
            copy_utf8(after, sizeof(after), bullet + 3, strlen(bullet + 3));
            *bullet = 0;
            trim(label, LEADING, TRAILING);
            if (generic_label(label)) memcpy(label, after, strlen(after) + 1);
            trim(label, LEADING, TRAILING);
        }
        // Numbered lists: "1. Name", "02) Name".
        size_t digits = 0;
        while (isdigit((unsigned char)label[digits])) digits++;
        if (digits > 0 && digits <= 3 && (label[digits] == '.' || label[digits] == ')') && label[digits + 1] == ' ') {
            memmove(label, label + digits + 1, strlen(label + digits + 1) + 1);
            trim(label, LEADING, TRAILING);
        }

        bool credit = false;
        static const char *const credits[] = {"music by:", "music by ", "music used:", "background music:", "music:", "song:", "songs:", "track:", "bgm:", "song name:", "song title:", "music -", "song -"};
        for (size_t c = 0; !chapters && c < sizeof(credits) / sizeof(credits[0]); c++) if (strip_word(label, credits[c])) { credit = true; break; }
        bool empty = label[0] == 0 || generic_label(label);
        Entry *last = list->count > first ? &list->items[list->count - 1] : NULL;
        bool blank = true;
        for (size_t i = 0; i < length && blank; i++) blank = isspace((unsigned char)line[i]);

        bool exact = false;
        if (blank) {
            // Links may follow after a gap only for credit lines (handled by distance).
            if (gapEnds && !sawTimed) timedSongs = false;
        } else if (start >= 0) {
            Entry *entry = entry_add(list);
            if (!entry) return;
            entry->start = start;
            entry->end = end;
            entry->line = lineNumber;
            entry->song = !chapters && (kind != MTPLinkOther || timedSongs || credit) && !(empty && kind == MTPLinkOther);
            sawTimed = true;
            copy_utf8(entry->title, sizeof(entry->title), label, strlen(label));
            if (kind != MTPLinkOther) memcpy(entry->url, url, sizeof(url));
        } else if (kind != MTPLinkOther) {
            bool near = last && lineNumber - last->line <= (last->credit ? 5 : 2);
            if (empty && near && (kind == MTPLinkSong || last->song || last->credit)) {
                // A bare link below an entry belongs to that entry.
                if (last->url[0] == 0 || (mtp_link_kind(last->url, strlen(last->url)) < kind)) memcpy(last->url, url, sizeof(url));
                last->song = true;
                last->line = lineNumber;
            } else if (kind == MTPLinkSong || credit || (section && has_separator(label))) {
                const char *title = !empty ? label : (lineNumber - previousLine <= 2 ? previous : "");
                Entry *entry = entry_add(list);
                if (!entry) return;
                entry->song = true;
                entry->line = lineNumber;
                copy_utf8(entry->title, sizeof(entry->title), title, strlen(title));
                memcpy(entry->url, url, sizeof(url));
            }
        } else if (credit && !empty) {
            Entry *entry = entry_add(list);
            if (!entry) return;
            entry->credit = true;
            entry->line = lineNumber;
            copy_utf8(entry->title, sizeof(entry->title), label, strlen(label));
        } else if (is_music_heading(label, &exact) || (credit && empty)) {
            size_t used = length;
            while (used > 0 && isspace((unsigned char)line[used - 1])) used--;
            bool heading = exact || line[used - 1] == ':' || !strchr(label, ' ');
            section = true;
            timedSongs = exact || !hasLink;
            gapEnds = hasLink || !heading; // "Music from Artlist", then a gap: not a list
            sawTimed = false;
        } else if (is_other_heading(line, length, label)) {
            section = timedSongs = false;
        } else {
            gapEnds = true;                // songs without times; a list after a gap is another one
        }
        if (!blank && start < 0 && kind == MTPLinkOther && !empty) {
            copy_utf8(previous, sizeof(previous), label, strlen(label));
            previousLine = lineNumber;
        }
        line = newline ? newline + 1 : NULL;
    }
}

static int compare_entries(const void *a, const void *b) {
    const Entry *x = a, *y = b;
    bool tx = x->start >= 0, ty = y->start >= 0;
    if (tx != ty) return tx ? -1 : 1;
    if (tx && x->start != y->start) return x->start < y->start ? -1 : 1;
    return (x->line > y->line) - (x->line < y->line);
}

size_t mtp_songs_parse(const char *description, const char *chapters, MTPSong *out, size_t capacity) {
    if (!description || !out) return 0;
    EntryList list = {0};
    parse_text(description, false, &list);
    size_t described = list.count;
    if (chapters) parse_text(chapters, true, &list);

    // Songs without a position: a timestamped line or chapter with the same name.
    for (size_t i = 0; i < described; i++) {
        Entry *song = &list.items[i];
        if (!song->song || song->start >= 0 || !song->title[0]) continue;
        for (size_t j = 0; j < list.count; j++) {
            Entry *timed = &list.items[j];
            if (timed->start < 0 || (timed->song && timed->url[0]) || !same_name(song->title, timed->title)) continue;
            song->start = timed->start;
            song->end = timed->end;
            timed->song = false;
            break;
        }
    }
    // A song ends where the next timestamp begins.
    for (size_t i = 0; i < described; i++) {
        Entry *song = &list.items[i];
        if (!song->song || song->start < 0 || song->end >= 0) continue;
        for (size_t j = 0; j < list.count; j++) {
            long next = list.items[j].start;
            if (next > song->start && (song->end < 0 || next < song->end)) song->end = next;
        }
    }
    if (described) qsort(list.items, described, sizeof(Entry), compare_entries);
    size_t count = 0;
    for (size_t i = 0; i < described && count < capacity; i++) {
        Entry *song = &list.items[i];
        if (!song->song) continue;
        bool duplicate = false;
        for (size_t j = 0; j < count && !duplicate; j++)
            duplicate = (song->start < 0 || song->start == out[j].start)
                && ((song->url[0] && strcmp(song->url, out[j].url) == 0) || (song->title[0] && strcmp(song->title, out[j].title) == 0));
        if (duplicate) continue;
        out[count].start = song->start;
        out[count].end = song->end;
        out[count].chapterStart = out[count].chapterEnd = -1;
        out[count].chapter[0] = 0;
        memcpy(out[count].title, song->title, sizeof(song->title));
        memcpy(out[count].url, song->url, sizeof(song->url));
        count++;
    }
    free(list.items);
    return count;
}

// ---------------------------------------------------------------------------
// Song lists on Pastebin
// ---------------------------------------------------------------------------

/// Length of the paste ID in a pastebin.com link, 0 when it isn't one.
static size_t paste_id(const char *url, size_t length, const char **id) {
    if (ci_prefix(url, length, "https://")) { url += 8; length -= 8; }
    else if (ci_prefix(url, length, "http://")) { url += 7; length -= 7; }
    if (ci_prefix(url, length, "www.")) { url += 4; length -= 4; }
    if (!ci_prefix(url, length, "pastebin.com/")) return 0;
    url += 13; length -= 13;
    if (ci_prefix(url, length, "raw/")) { url += 4; length -= 4; }
    size_t n = 0;
    while (n < length && isalnum((unsigned char)url[n])) n++;
    if (n < 6 || n > 12 || (n < length && !strchr("/?#", url[n]))) return 0; // also skips /u/name
    *id = url;
    return n;
}

static bool about_music(const char *label) {
    static const char *const words[] = {"music", "song", "track", "bgm", "playlist"};
    size_t length = strlen(label);
    if (length == 0 || length > 80) return false;
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) if (ci_find(label, length, words[i])) return true;
    return false;
}

/// The line without its links, trimmed. `url` gets the first link.
static void split_line(const char *line, size_t length, char *label, size_t size, const char **url, size_t *urlLength) {
    size_t n = 0;
    *url = NULL;
    *urlLength = 0;
    for (size_t i = 0; i < length;) {
        if (ci_prefix(line + i, length - i, "http://") || ci_prefix(line + i, length - i, "https://")) {
            size_t start = i;
            while (i < length && !isspace((unsigned char)line[i])) i++;
            size_t used = i - start;
            while (used > 0 && strchr(").,;]>\"'", line[start + used - 1])) used--;
            if (!*url) { *url = line + start; *urlLength = used; }
            continue;
        }
        if (n + 1 < size) label[n++] = line[i];
        i++;
    }
    label[n] = 0;
    trim(label, LEADING, TRAILING);
}

bool mtp_song_list_link(const char *description, char *out, size_t size) {
    bool heading = false; // the last line with text was about music and had no link
    for (const char *line = description; line && *line;) {
        const char *newline = strchr(line, '\n'), *url, *id;
        size_t length = newline ? (size_t)(newline - line) : strlen(line), urlLength;
        char label[MTP_SONG_TITLE_LEN];
        split_line(line, length, label, sizeof(label), &url, &urlLength);
        size_t n = url ? paste_id(url, urlLength, &id) : 0;
        if (n && (about_music(label) || (heading && label[0] == 0))) {
            static const char base[] = "https://pastebin.com/raw/";
            if (sizeof(base) + n > size) return false;
            memcpy(out, base, sizeof(base) - 1);
            memcpy(out + sizeof(base) - 1, id, n);
            out[sizeof(base) - 1 + n] = 0;
            return true;
        }
        if (url || label[0]) heading = !url && about_music(label);
        line = newline ? newline + 1 : NULL;
    }
    return false;
}

/// The chapter a heading names: the same name, or one that contains the other
/// ("Chuck Norris" and "Chuck"). Lists follow the video, so later ones win.
static const Entry *find_chapter(const EntryList *chapters, const char *heading, const Entry *after) {
    char name[MTP_SONG_TITLE_LEN], other[MTP_SONG_TITLE_LEN];
    normalize(heading, name, sizeof(name));
    if (!name[0]) return NULL;
    size_t first = after ? (size_t)(after - chapters->items) + 1 : 0;
    for (int loose = 0; loose < 2; loose++) {
        for (size_t i = 0; i < chapters->count; i++) {
            const Entry *chapter = &chapters->items[(first + i) % chapters->count];
            normalize(chapter->title, other, sizeof(other));
            if (!loose ? strcmp(name, other) == 0
                       : (strlen(name) >= 5 && strlen(other) >= 5 && (strstr(name, other) || strstr(other, name)))) return chapter;
        }
    }
    return NULL;
}

size_t mtp_song_list_parse(const char *text, const char *description, const char *chapters, MTPSong *out, size_t capacity) {
    if (!text || !out || capacity == 0) return 0;
    // A list with times reads like a tracklist in a description.
    static const char heading[] = "Tracklist:\n";
    size_t textLength = strlen(text);
    char *tracklist = malloc(sizeof(heading) + textLength);
    if (!tracklist) return 0;
    memcpy(tracklist, heading, sizeof(heading) - 1);
    memcpy(tracklist + sizeof(heading) - 1, text, textLength + 1);
    size_t count = mtp_songs_parse(tracklist, NULL, out, capacity);
    free(tracklist);
    if (count && out[0].start >= 0) return count; // positioned songs come first

    EntryList timed = {0};
    if (chapters) parse_text(chapters, true, &timed);
    if (timed.count == 0 && description) parse_text(description, true, &timed);
    size_t kept = 0;
    for (size_t i = 0; i < timed.count; i++) if (timed.items[i].start >= 0) timed.items[kept++] = timed.items[i];
    timed.count = kept;
    if (kept) qsort(timed.items, kept, sizeof(Entry), compare_entries);

    const Entry *chapter = NULL, *last = NULL;
    count = 0;
    for (const char *line = text; line && *line && count < capacity;) {
        const char *newline = strchr(line, '\n'), *url;
        size_t length = newline ? (size_t)(newline - line) : strlen(line), urlLength;
        while (length > 0 && isspace((unsigned char)line[length - 1])) length--;
        char label[MTP_SONG_TITLE_LEN];
        split_line(line, length, label, sizeof(label), &url, &urlLength);
        char end = length ? line[length - 1] : 0;
        bool song = has_separator(label) || (url && mtp_link_kind(url, urlLength) == MTPLinkSong);
        const Entry *named = song || url ? NULL : find_chapter(&timed, label, last);
        if (label[0] && !url && ((end == ')' && !memchr(line, '(', length)) || end == ':' || named)) {
            chapter = named ? named : find_chapter(&timed, label, last);
            if (chapter) last = chapter;
        } else if (song) {
            size_t digits = 0; // "1. Name", "02) Name"
            while (isdigit((unsigned char)label[digits])) digits++;
            if (digits > 0 && digits <= 3 && (label[digits] == '.' || label[digits] == ')') && label[digits + 1] == ' ')
                memmove(label, label + digits + 2, strlen(label + digits + 2) + 1);
            MTPSong *entry = &out[count];
            memset(entry, 0, sizeof(*entry));
            entry->start = entry->end = entry->chapterStart = entry->chapterEnd = -1;
            memcpy(entry->title, label, sizeof(entry->title));
            if (url && urlLength < sizeof(entry->url)) memcpy(entry->url, url, urlLength);
            if (chapter) {
                entry->chapterStart = chapter->start;
                for (const Entry *next = chapter + 1; next < timed.items + timed.count; next++)
                    if (next->start > chapter->start) { entry->chapterEnd = next->start; break; }
                memcpy(entry->chapter, chapter->title, sizeof(entry->chapter));
            }
            bool duplicate = false;
            for (size_t i = 0; i < count && !duplicate; i++)
                duplicate = out[i].chapterStart == entry->chapterStart && strcmp(out[i].title, entry->title) == 0;
            if (!duplicate) count++;
        }
        line = newline ? newline + 1 : NULL;
    }
    free(timed.items);
    return count;
}

// ---------------------------------------------------------------------------
// Fingerprints: spectral peaks paired into (f1, f2, dt) landmarks, which
// survive speech, mixing and lossy compression.
// ---------------------------------------------------------------------------

enum {
    kWindow = 1024, kHop = 256, kBins = kWindow / 2,
    kLowBin = 12, kHighBin = 480,
    kTimeReach = 5, kBinReach = 7,           // a peak dominates this neighbourhood
    kRing = 2 * kTimeReach + 1,
    kMaxDelta = 63, kFanOut = 10, kPairBins = 63,
    kPeakRing = 1024,
};

typedef struct { uint32_t frame; uint16_t bin; } Peak;

struct MTPFingerprinter {
    float window[kWindow], cosines[kWindow / 2], sines[kWindow / 2];
    float input[kWindow];
    size_t filled;
    float ring[kRing][kBins];
    uint32_t frames;
    Peak peaks[kPeakRing];
    size_t peakCount;
    uint8_t fan[kPeakRing];
    MTPLandmark *landmarks;
    size_t count, capacity;
    bool failed;
};

MTPFingerprinter *mtp_fp_create(void) {
    MTPFingerprinter *fp = calloc(1, sizeof(*fp));
    if (!fp) return NULL;
    const double pi = 3.14159265358979323846;
    for (int i = 0; i < kWindow; i++) fp->window[i] = (float)(0.5 - 0.5 * cos(2 * pi * i / (kWindow - 1)));
    for (int i = 0; i < kWindow / 2; i++) {
        fp->cosines[i] = (float)cos(2 * pi * i / kWindow);
        fp->sines[i] = (float)-sin(2 * pi * i / kWindow);
    }
    return fp;
}

void mtp_fp_free(MTPFingerprinter *fp) {
    if (!fp) return;
    free(fp->landmarks);
    free(fp);
}

static void spectrum(const MTPFingerprinter *fp, float *out) {
    float re[kWindow], im[kWindow] = {0};
    for (unsigned i = 0; i < kWindow; i++) {
        unsigned r = 0;
        for (unsigned bit = 1, value = i; bit < kWindow; bit <<= 1, value >>= 1) r = (r << 1) | (value & 1);
        re[r] = fp->input[i] * fp->window[i];
    }
    for (int size = 2; size <= kWindow; size <<= 1) {
        int half = size / 2, step = kWindow / size;
        for (int base = 0; base < kWindow; base += size) {
            for (int k = 0; k < half; k++) {
                float wr = fp->cosines[k * step], wi = fp->sines[k * step];
                float *ar = &re[base + k], *ai = &im[base + k], *br = &re[base + k + half], *bi = &im[base + k + half];
                float tr = *br * wr - *bi * wi, ti = *br * wi + *bi * wr;
                *br = *ar - tr; *bi = *ai - ti;
                *ar += tr; *ai += ti;
            }
        }
    }
    for (int i = 0; i < kBins; i++) out[i] = re[i] * re[i] + im[i] * im[i];
}

static void add_peak(MTPFingerprinter *fp, uint32_t frame, int bin) {
    size_t oldest = fp->peakCount > kPeakRing ? fp->peakCount - kPeakRing : 0;
    // Pair with earlier peaks (each earlier peak fans out to at most kFanOut).
    for (size_t i = oldest; i < fp->peakCount; i++) {
        size_t slot = i % kPeakRing;
        Peak anchor = fp->peaks[slot];
        uint32_t delta = frame - anchor.frame;
        int shift = bin - anchor.bin;
        if (delta < 2 || delta > kMaxDelta || shift < -kPairBins || shift > kPairBins || fp->fan[slot] >= kFanOut) continue;
        if (fp->count == fp->capacity) {
            size_t capacity = fp->capacity ? fp->capacity * 2 : 4096;
            MTPLandmark *grown = realloc(fp->landmarks, capacity * sizeof(MTPLandmark));
            if (!grown) { fp->failed = true; return; }
            fp->landmarks = grown;
            fp->capacity = capacity;
        }
        fp->fan[slot]++;
        fp->landmarks[fp->count++] = (MTPLandmark){((uint32_t)anchor.bin << 13) | ((uint32_t)(shift + 64) << 6) | delta, anchor.frame};
    }
    size_t slot = fp->peakCount++ % kPeakRing;
    fp->peaks[slot] = (Peak){frame, (uint16_t)bin};
    fp->fan[slot] = 0;
}

static void find_peaks(MTPFingerprinter *fp, uint32_t frame) {
    const float *current = fp->ring[frame % kRing];
    for (int bin = kLowBin; bin < kHighBin; bin++) {
        float value = current[bin];
        if (value < 1e-6f) continue;
        bool peak = true;
        for (int b = bin - kBinReach; b <= bin + kBinReach && peak; b++) if (b != bin && current[b] >= value) peak = false;
        for (int r = 0; r < kRing && peak; r++) {
            const float *other = fp->ring[r];
            if (other == current) continue;
            for (int b = bin - kBinReach; b <= bin + kBinReach && peak; b++) if (other[b] >= value) peak = false;
        }
        if (peak) { add_peak(fp, frame, bin); bin += kBinReach; }
    }
}

static void add_frame(MTPFingerprinter *fp) {
    spectrum(fp, fp->ring[fp->frames % kRing]);
    fp->frames++;
    if (fp->frames > kTimeReach) find_peaks(fp, fp->frames - 1 - kTimeReach);
}

bool mtp_fp_feed(MTPFingerprinter *fp, const float *samples, size_t count) {
    if (!fp) return false;
    while (count > 0 && !fp->failed) {
        size_t take = kWindow - fp->filled;
        if (take > count) take = count;
        memcpy(fp->input + fp->filled, samples, take * sizeof(float));
        fp->filled += take;
        samples += take;
        count -= take;
        if (fp->filled == kWindow) {
            add_frame(fp);
            memmove(fp->input, fp->input + kHop, (kWindow - kHop) * sizeof(float));
            fp->filled = kWindow - kHop;
        }
    }
    return !fp->failed;
}

const MTPLandmark *mtp_fp_finish(MTPFingerprinter *fp, size_t *count) {
    if (count) *count = 0;
    if (!fp || fp->failed) return NULL;
    memset(fp->input, 0, sizeof(fp->input));
    for (int i = 0; i < kTimeReach; i++) add_frame(fp);
    if (count) *count = fp->count;
    return fp->landmarks;
}

static int compare_landmarks(const void *a, const void *b) {
    const MTPLandmark *x = a, *y = b;
    if (x->hash != y->hash) return x->hash < y->hash ? -1 : 1;
    return (x->frame > y->frame) - (x->frame < y->frame);
}

static int compare_frames(const void *a, const void *b) {
    uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
    return (x > y) - (x < y);
}

typedef struct { int32_t offset; uint32_t frame; } Hit;

static int compare_hits(const void *a, const void *b) {
    const Hit *x = a, *y = b;
    if (x->offset != y->offset) return x->offset < y->offset ? -1 : 1;
    return (x->frame > y->frame) - (x->frame < y->frame);
}

static bool match_landmarks(const MTPLandmark *clip, size_t clipCount, const MTPLandmark *video, size_t videoCount, MTPSongMatch *match) {
    const int minimumScore = 24;
    if (clipCount == 0 || videoCount == 0) return false;
    MTPLandmark *index = malloc(clipCount * sizeof(*index));
    Hit *hits = NULL;
    uint32_t *frames = NULL;
    size_t hitCount = 0, hitCapacity = 0;
    bool found = false;
    if (!index) return false;
    memcpy(index, clip, clipCount * sizeof(*index));
    qsort(index, clipCount, sizeof(*index), compare_landmarks);
    size_t unique = 1;
    for (size_t i = 1; i < clipCount; i++) if (compare_landmarks(&index[i], &index[unique - 1]) != 0) index[unique++] = index[i];
    clipCount = unique;

    for (size_t i = 0; i < videoCount; i++) {
        size_t low = 0, high = clipCount;
        while (low < high) {
            size_t middle = (low + high) / 2;
            if (index[middle].hash < video[i].hash) low = middle + 1; else high = middle;
        }
        for (; low < clipCount && index[low].hash == video[i].hash; low++) {
            if (hitCount == hitCapacity) {
                hitCapacity = hitCapacity ? hitCapacity * 2 : 4096;
                Hit *grown = realloc(hits, hitCapacity * sizeof(Hit));
                if (!grown) goto done;
                hits = grown;
            }
            hits[hitCount++] = (Hit){(int32_t)video[i].frame - (int32_t)index[low].frame, video[i].frame};
        }
    }
    if (hitCount < (size_t)minimumScore) goto done;
    qsort(hits, hitCount, sizeof(Hit), compare_hits);

    // Densest group of hits whose offsets agree within one frame.
    size_t bestStart = 0, bestCount = 0;
    for (size_t start = 0, end = 0; start < hitCount; start++) {
        while (end < hitCount && hits[end].offset - hits[start].offset <= 1) end++;
        if (end - start > bestCount) { bestCount = end - start; bestStart = start; }
    }
    double span = (double)(hits[hitCount - 1].offset - hits[0].offset) + 1;
    double chance = 2.0 * (double)hitCount / span;
    if (bestCount < (size_t)minimumScore || (double)bestCount < chance * 6) goto done;

    // The part of the video that matched: the longest run without a 6 s gap.
    frames = malloc(bestCount * sizeof(*frames));
    if (!frames) goto done;
    for (size_t i = 0; i < bestCount; i++) frames[i] = hits[bestStart + i].frame;
    qsort(frames, bestCount, sizeof(*frames), compare_frames);
    const uint32_t gap = 6 * MTP_FP_SAMPLE_RATE / kHop;
    size_t runStart = 0, longStart = 0, longCount = 0;
    for (size_t i = 0; i < bestCount; i++) {
        if (i > 0 && frames[i] - frames[i - 1] > gap) runStart = i;
        if (i - runStart + 1 > longCount) { longCount = i - runStart + 1; longStart = runStart; }
    }
    if (longCount < (size_t)minimumScore / 2) goto done;
    match->start = (double)frames[longStart] * kHop / MTP_FP_SAMPLE_RATE;
    match->end = ((double)frames[longStart + longCount - 1] * kHop + kWindow) / MTP_FP_SAMPLE_RATE;
    match->score = (int)bestCount;
    found = true;
done:
    free(index);
    free(hits);
    free(frames);
    return found;
}

bool mtp_fp_match(const float *clip, size_t samples, const MTPLandmark *video, size_t videoCount, MTPSongMatch *match) {
    if (!clip || !video || !match) return false;
    // The clip never lines up with the video's frame grid, so fingerprint it at
    // several sub-frame shifts. This costs little and finds much quieter music.
    enum { kShifts = 4 };
    MTPLandmark *all = NULL;
    size_t total = 0;
    bool ok = true;
    for (int shift = 0; shift < kShifts && ok; shift++) {
        size_t skip = (size_t)shift * kHop / kShifts, count = 0;
        if (samples <= skip) break;
        MTPFingerprinter *fp = mtp_fp_create();
        ok = fp && mtp_fp_feed(fp, clip + skip, samples - skip);
        const MTPLandmark *landmarks = ok ? mtp_fp_finish(fp, &count) : NULL;
        if (count) {
            MTPLandmark *grown = realloc(all, (total + count) * sizeof(*all));
            if (grown) {
                all = grown;
                memcpy(all + total, landmarks, count * sizeof(*all));
                total += count;
            } else ok = false;
        }
        mtp_fp_free(fp);
    }
    ok = ok && match_landmarks(all, total, video, videoCount, match);
    free(all);
    return ok;
}

bool mtp_fp_match_between(const float *clip, size_t samples, const MTPLandmark *video, size_t videoCount,
                          double from, double to, MTPSongMatch *match) {
    if (!video || videoCount == 0) return false;
    const double framesPerSecond = (double)MTP_FP_SAMPLE_RATE / kHop;
    MTPLandmark *part = malloc(videoCount * sizeof(*part));
    if (!part) return false;
    size_t count = 0; // keeps the order, which matching relies on
    for (size_t i = 0; i < videoCount; i++)
        if (video[i].frame >= from * framesPerSecond && (to < 0 || video[i].frame < to * framesPerSecond)) part[count++] = video[i];
    bool found = mtp_fp_match(clip, samples, part, count, match);
    free(part);
    return found;
}
