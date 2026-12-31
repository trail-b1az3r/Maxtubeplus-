# MaxTubePlus testing

This page separates what has been **verified** from what still **requires a device**. Nothing here claims device results that were not obtained.

## Verified (automated, reproducible)

| Check | How | Where |
|---|---|---|
| Core logic: version gating, duration/count/age parsing, filter combinations and individual removal, recency/relevance sort, suppression threshold (min 2, decay, auto-off), surfaces where suppression is allowed, DeArrow title formatting, dock arrangement (Subscriptions injection, hiding, ordering, never empty), search `sp` encoding against known YouTube values (`EgIQAQ==`, `CAI=`), protobuf exact-string matching, thumbnail video-ID extraction, retry back-off, format picking, song link and tracklist parsing, audio fingerprint matching | `Tests/run_tests.sh`, 180 checks, built with ASan and UBSan | CI `checks` job and locally |
| IPA tooling: bundle/version/decryption gate, Info.plist patch (idempotent, keeps binary format), and **failure when a bundled dylib is not loaded** (no silently skipped tweaks) | `Tests/test_ipa_tool.py` with synthetic IPAs and fat/thin Mach-O | CI and locally |
| Static checks: Logos `%hook/%group`/`%end` balance, every source listed in the Makefile, every module installer defined and called, no signing material or binaries committed, workflow YAML parses | `scripts/static_checks.sh` | CI and locally |
| The tweak compiles and links with `-Wall -Werror` (arm64, iOS 15 target, iPhoneOS 16.5 SDK) | Theos + L1ghtmann iOS toolchain on Linux (local and CI); Theos + Xcode on macOS (CI) | `maxtubeplus_ci.yml` |
| Live third-party APIs return the shapes the parsers expect | `curl` against DeArrow branding, the DeArrow thumbnail service, YouTube oEmbed and the RYD votes API (2026-11-11) | manual |
| YTPlus 6.0b2 and 6.0 internals used by the dock layer (`YTPTabHelper` class methods) | `otool -oV` plus selector-reference resolution on the shipped dylib | manual (see MODERN_UI_INVESTIGATION.md) |

## Verified against a real YouTube 21.47.6 build (static, not on a device)

The class, method and instance variable lists of a decrypted 21.47.6 app were read out and compared with everything MaxTubePlus hooks or calls.
- **Present:** every hook target for this version, including `YTFloatingPivotBarView -setRenderer:` (the floating menu), `YTModularPlayerBarView` and `YTInlinePlayerBarContainerView`. Selectors that are absent are only fallbacks for older YouTube versions, or belong to YTPlus, and are checked before use.
- **Fixed after this analysis:**
  - The + tab is an icon-only item with no `renderer`, so touch and hold did nothing. It is now found through the tab's own `-pivotIdentifier`, and takes priority over YouTube's long press.
  - The Songs button now sits after the chapter title, which is a plain label (`currentTimeTitleLabel`).
  - Song markers use the bar's own `-barFrame`.

## Verified against a real YouTube 21.45.4 build (static, not on a device)

A decrypted MaxTube IPA (YouTube 21.45.4, YTPlus 6.0) was analyzed with `otool -oV` plus selector resolution.
- **Present:** every class and selector MaxTubePlus hooks or calls, including the settings group APIs, `YTIElementRenderer -elementData`, `YTPivotBarView -setRenderer:`, the `YTIPivotBarRenderer` factory, `YTCommandResponderEvent`, `YTActionSheetAction` factories and `-setHandler:`, toast events and `YTUIUtils`.
- **Fixed after this analysis:**
  - Menu sheets now present via `-presentFromView:animated:completion:` (the old `-presentFromView:` is gone).
  - Stream formats are reached via `YTSingleVideo -playbackData -video` (`-[YTSingleVideo video]` is gone).
  - YouTube's search-filter button sends `YTShowSearchFiltersResponderEvent`, which MaxTubePlus now intercepts directly.
- **End-to-end patch run:** the same IPA, downloaded from an iCloud Drive link, was patched with the real `cyan` inject step. `MaxTubePlus.dylib` was injected and loaded, and YTPlus, YouGroupSettings and the Safari extension were kept.

: requires YouTube 21.47.6 on a device

The app has only been analyzed, **not** run, here. Every item below needs a device run. Settings › MaxTubePlus shows live status for each module to help with this. Turn on *General › Debug logging* and read Console with the filter `com.maxtubeplus`.

### Modern UI matrix

| Floating menu | iOS spoof | Expected | Status |
|---|---|---|---|
| on | off | Floating menu, customizable dock, Subscriptions present and opens the feed | needs device |
| on | on | YouTube falls back to the classic bar; behavior as before, and the spoof is reported in settings | needs device |
| off (classic) | off | Classic bar, YTPlus customization as before (classic hook + `YTPTabHelper`) | needs device |
| on | off, custom dock | YTPlus tab editor order/visibility applied to the floating bar | needs device |
| on | off, Subscriptions on/off | Tab appears/disappears; survives restart | needs device |

Also check:
- Restart persistence.
- Hide/restore of each tab.
- Switching the compatibility switch.
- That *Modern UI › Hooks* lists at least one floating consumer.

### Topics, tags and bans

- **Topics:** add an included topic, then search. Only results mentioning it remain. Add an excluded topic and its results disappear. A one-letter typo and different upper/lower case still match. *Exact spelling* stops only the typo and *Match case* only the case.
- **Tags:** `#tag` terms match whole hashtags. "Open hashtag page" opens YouTube's hashtag feed.
- **Bans:** ban an `@handle`. The handle resolves to a name and channel ID in the list, and their videos, Shorts and posts vanish from Home, Search and Subscriptions. The Shorts player skips them. Their channel page still opens. Unban restores everything.
- **Flexible dates:** "This week" with *Flexible dates* keeps an 8-day-old video, and the strict setting hides it.

### Read description, song chapters and uploads

These were compiled, but have not been run in YouTube. The hook points on the player bar come from the open-source YTVideoOverlay and iSponsorBlock tweaks.

Checked off-device (2026-12-21): the parser on live descriptions, and the audio matcher on real songs. Seven 8 to 30 second excerpts of Apple previews were mixed 6 to 15 dB below podcast speech in a 10-minute file encoded at 48 kbps AAC. All seven were found and none of the four absent songs matched.

- **Read description:** open ⋯ on a thumbnail on Home, Search and Subscriptions. The sheet shows that video's description, and links open.
- **Song chapters:**
  - With timestamps, without timestamps, and with chapters of the same name.
  - The Songs button sits beside Chapters in portrait and fullscreen, and fades with the controls.
  - Markers line up with the songs, stay below the scrubber dot, and disappear during ads and live streams.
  - A description with "Music: https://pastebin.com/…" (for example `JN38JoH5Vec`): the list shows the paste's songs with their chapter, tapping one goes to that chapter, and purple appears only where a song was found by sound. A list of 80 songs takes about five minutes to check.
  - Turning the setting off removes both.
  - Without Wi-Fi and with cellular off, the list says it waits for Wi-Fi.
- **Uploads:**
  - The action appears in the Create menu. If + opens the camera, touch and hold + opens the page.
  - A video from Files is saved to Photos and is the newest item in YouTube's uploader.
  - After the first upload, YouTube's screens close and the second is offered.

### Settings

- Settings › MaxTubePlus appears (first under "MaxTube Extras Tweaks" in current MaxTube builds, in "Tweaks" with only YouGroupSettings, otherwise in YouTube's first group).
- `youtube://maxtubeplus` opened from Safari shows the MaxTubePlus settings even if the section is missing.

### Other modules

- **Downloads:**
  - Queue a video from the player's settings menu, the Shorts ⋯ menu, or the ⋯ of the playing video's own thumbnail.
  - The action must not appear in speed, quality, caption, audio track, playlist, sort, comment or other videos' menus.
  - Background the app, then terminate it from the app switcher while it runs. On relaunch the download should be recovered.
  - Check pause, resume, cancel and retry.
  - Wait more than 6 hours so the stream link expires, then confirm the 403 message appears.
  - Check that the merged MP4 plays and that audio-only M4A works.
  - Check the file appears in the Files app.
  - Check notifications.
  - Check that YTPlus's own Download button still works.
- **DeArrow:**
  - Feed titles and thumbnails are replaced for videos with submissions.
  - Videos without submissions are unchanged.
  - The title and thumbnail switches work independently.
- **120Hz:**
  - On a ProMotion iPhone, use Quartz Debug or the developer FPS HUD while scrolling feeds: expect up to 120Hz.
  - Video playback cadence should be unchanged.
  - On a 60Hz device the module reports itself inactive.
- **Creator suppression:**
  - "Don't recommend channel" N−1 times: the creator is not hidden.
  - The Nth time: the creator is hidden on Home and Shorts.
  - It still appears in search and on the channel page.
  - Restore works.
  - The manual "Suppress creator" action works.
- **Advanced search:**
  - Search, then tap YouTube's filter button: the MaxTubePlus panel opens instead of YouTube's sheet; Apply re-runs the search. If YouTube's sheet still appears, enable General › Debug logging and check *Advanced Search › Status* ("last replaced via").
  - Combine duration range, minimum likes and recency.
  - Remove one filter.
  - Clear all.
  - Switch the sort and confirm the filters are kept.
  - Import a Takeout `comments.csv` and search it.

### Interaction checks

- All six modules enabled together, with and without the MaxTube extras.
- Gonerino and MaxTubePlus suppression together: both filter independently.
- YTPlus's tab editor and the MaxTubePlus floating-menu layer together.
