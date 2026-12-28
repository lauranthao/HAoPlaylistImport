# HAo Playlist Import

Import playlists from other music platforms into Apple Music. Standalone iOS app, iOS 18+, native SwiftUI.

[简体中文](README.md)

## How to use

1. Authorize Apple Music (creating playlists needs a subscription).
2. Pick a platform on the home tab, paste a playlist link or share text, tap "Read and match"; or tap "Scan" to scan a playlist QR code.
3. Preview matched / unmatched songs, each match with a match score; tap an unmatched row to pick manually, or skip it. The minimum match score is adjustable in Settings; matches below it are not auto-accepted.
4. Tap "Create playlist in Apple Music"; the result reports added / failed counts and is saved to the Records tab, where unsuccessful songs can be retried without re-pasting the link.

## Sources

- Playlist links or share text from Spotify, NetEase Cloud Music, QQ Music, KuGou, KuWo, Bodian and Qishui (short links are followed automatically; Spotify playlists must be public).
- Plain text: one "Title - Artist" per line, optional trailing length such as `3:45`.
- Migu: its public endpoints need a login session, so playlists cannot be read yet; the app says so plainly.

## Matching

Tiered matching to avoid wrong versions: tier 1 is strict (title, version markers, every artist, length within three seconds, album agreeing); tier 2 drops the album requirement (the same recording sits on singles, deluxe editions and compilations under different album names) with length within five seconds; tier 3 uses an agreeing album when no length is known. Version markers (live / remaster / instrumental / remix …) must agree at every tier, so a live cut never substitutes for the studio cut. Lower-tier matches are labelled in the list. Search failures report the real error and are counted separately from genuine non-matches; if MusicKit catalog search fails, matching falls back to the public catalog search (playlist creation still goes through MusicKit). Large playlists match three at a time, can be stopped midway, and resume from where they left off.

Public catalog search walks CN → TW → HK → US → JP → SG one region at a time (stopping as soon as a recording verifies), tries query variants (original, simplified, traditional, bracket-stripped, title-only), and merges/dedupes results across regions; alternate regional ids for the same recording are kept. Unmatched rows state the reason (not in catalog, wrong version, length mismatch, wrong artist, …) with a per-reason summary. Before creating the playlist, every matched song is resolved in your own storefront (alternate regional ids, then a re-search verified by the same matcher); if none resolve, no empty playlist is created. The playlist is then created with the first batch of songs in one call, the rest are added one by one, and a refused add retries after adding the song to your library first. Add failures report the real error, categorized and counted, and each failed row shows its reason.

## Limits

- Creating playlists needs an Apple Music subscription.
- A self-signed install may lack the MusicKit entitlement; authorization or playlist creation then fails and the app reports it.
- Songs missing from the Apple Music catalog cannot be matched; skip them or pick manually.
- The source playlist must be publicly readable.

## Development

Generate the project with XcodeGen: `xcodegen generate`, then open `HAoPlaylistImport.xcodeproj`. Bundle ID `com.haostudio.playlistimport`.

All features are free: no membership, no in-app purchases, no paywall.

Publisher: HAo Studio
