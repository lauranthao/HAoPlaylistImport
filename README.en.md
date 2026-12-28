# HAo Playlist Import

Import playlists from other music platforms into Apple Music. Standalone iOS app, iOS 18+, native SwiftUI.

[简体中文](README.md)

## Interface

Four bottom tabs plus a mini player bar:

- **Library**: playlists / albums / artists segmented switch over your Apple Music library, tap to play.
- **Treasure**: recommended charts (most-played songs/albums per storefront: US/TW/HK/CN/JP/SG), search (songs/albums/artists, albums and artists open their tracks), playlist migration, merge playlists (select all, filter, de-dupe preview), cover wall (one cover per album, searchable, save high-res to Photos / share) and import records.
- **Memories**: library stats, listening stats (total plays, library duration, top artist/genre, music-age decade share), recently played / most played, favorites, shareable summary.
- **Settings**: name and motto, music services (Apple Music connection, real Last.fm scrobbling, playback in-app or jump to Apple Music), preferences (appearance, four app icons, settings icon style, mini-player next button, minimum match score, language, cache), background theme (effect toggle, gradient or your own photo, intensity, range, six theme colors), home-screen widget, tutorial, about and share.

Tap the mini bar for the player: big cover, scrubbing, previous / pause / next, star, repeat (off/all/one), shuffle, tap the cover for word-by-word lyrics (from LRCLIB, tap a line to seek). The home-screen widget (small/medium/lock screen) shows now playing, library counts and recent songs; tapping it opens the app, and play/pause/track changes sync to it.

## How to use

1. Authorize Apple Music (creating playlists needs a subscription).
2. Treasure → Playlist migration: paste a playlist link or share text, tap "Read and match", or scan a playlist QR code.
3. Preview matched / unmatched songs, each match with a match score; tap an unmatched row to pick manually, or skip it. The minimum match score is adjustable in Settings → Preferences.
4. Tap "Create playlist in Apple Music"; the result reports added / failed counts and is saved under Treasure → Import records, where unsuccessful songs can be retried without re-pasting the link.
5. Merge playlists: Treasure → Merge, pick two or more library playlists and combine them into one (de-duplicated). Cover wall: tap a cover to save / share it.

## Sources

- Playlist links or share text from Spotify, NetEase Cloud Music, QQ Music, KuGou, KuWo, Bodian and Qishui (short links are followed automatically; Spotify playlists must be public).
- Plain text: one "Title - Artist" per line, optional trailing length such as `3:45`.
- Migu: its public endpoints need a login session, so playlists cannot be read yet; the app says so plainly.

## Matching

Tiered matching to avoid wrong versions: tier 1 is strict (title, version markers, every artist, length within three seconds, album agreeing); tier 2 drops the album requirement (the same recording sits on singles, deluxe editions and compilations under different album names) with length within five seconds; tier 3 uses an agreeing album when no length is known. Version markers (live / remaster / instrumental / remix …) must agree at every tier, so a live cut never substitutes for the studio cut. Lower-tier matches are labelled in the list. Search failures report the real error and are counted separately from genuine non-matches; if MusicKit catalog search fails, matching falls back to the public catalog search (playlist creation still goes through MusicKit). Large playlists match three at a time, can be stopped midway, and resume from where they left off.

Public catalog search puts your account region first (US accounts search US, then TW → HK → CN → JP → SG), stopping as soon as a recording verifies, tries query variants (original, simplified, traditional, bracket-stripped, title-only), and merges/dedupes results across regions; alternate regional ids for the same recording are kept. Unmatched rows state the reason (not in catalog, wrong version, length mismatch, wrong artist, …) with a per-reason summary. Before adding, every matched song is swapped to your account region's id (a TW/HK id cannot join a US playlist), then the playlist is created and filled by store id through the system media library, which needs no MusicKit developer token; if that route is refused it falls back to MusicKit. Add failures report the real error, categorized and counted, and each failed row shows its reason.

## Limits

- Creating playlists needs an Apple Music subscription.
- On a self-signed install the catalog uses public search automatically (account region first, e.g. US first) and adding goes through the system media library; the UI speaks plainly and shows no error codes.
- Songs missing from the Apple Music catalog cannot be matched; skip them or pick manually.
- The source playlist must be publicly readable.
- The widget is a real WidgetKit extension; a self-signed install may strip the shared-container entitlement, in which case it shows an empty state and Settings → Widget says whether the current signing can share data.
- Last.fm: enter your own API key/secret (Keychain only), authorize once, and plays really scrobble (half the song or 4 minutes; failures queue and retry). No Last.fm password is stored. Playlist search is not offered by the public interface; the search page says so and points to the charts.
- Lyrics come from the public LRCLIB API; missing lyrics are stated plainly, and word highlighting is estimated from line timing.

## Development

Generate the project with XcodeGen: `xcodegen generate`, then open `HAoPlaylistImport.xcodeproj`. Bundle ID `com.haostudio.playlistimport`.

All features are free: no membership, no in-app purchases, no paywall.

Publisher: HAo Studio
