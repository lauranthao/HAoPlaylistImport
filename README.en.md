# HAo Playlist Import

Import playlists from other music platforms into Apple Music. Standalone iOS app, iOS 18+, native SwiftUI.

[简体中文](README.md)

## How to use

1. Authorize Apple Music (creating playlists needs a subscription).
2. Paste a playlist link or share text, tap "Read and match".
3. Preview matched / unmatched songs; tap an unmatched row to pick manually, or skip it.
4. Tap "Create playlist in Apple Music"; the result reports added / failed counts.

## Sources

- Playlist links or share text from NetEase Cloud Music, QQ Music, KuGou, KuWo, Bodian and Qishui (short links are followed automatically).
- Plain text: one "Title - Artist" per line, optional trailing length such as `3:45`.
- Migu: its public endpoints need a login session, so playlists cannot be read yet; the app says so plainly.

## Matching

Strict matching to avoid wrong versions: identical title, identical version markers (live / remaster / instrumental / remix …), every credited source artist present with the same lead, length within three seconds, and the album agreeing. Anything uncertain is left for a manual pick instead of substituting a near version.

## Limits

- Creating playlists needs an Apple Music subscription.
- A self-signed install may lack the MusicKit entitlement; authorization or playlist creation then fails and the app reports it.
- Songs missing from the Apple Music catalog cannot be matched; skip them or pick manually.
- The source playlist must be publicly readable.

## Development

Generate the project with XcodeGen: `xcodegen generate`, then open `HAoPlaylistImport.xcodeproj`. Bundle ID `com.haostudio.playlistimport`.

Publisher: HAo Studio
