import Foundation
import MusicKit

struct CatalogSong: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationMS: Int
    var cover: URL?
}

/// Strict same-recording verdict: cleaned title equal,
/// version markers equal (live/remaster/instrumental/…),
/// every credited source artist present on the candidate
/// with the same lead, length within three seconds when
/// both sides know it, and the album agreeing when both
/// sides name one. Anything looser imports a different
/// recording, which is worse than leaving it unmatched
/// for a manual pick.
enum Matcher {
    static func normalize(_ text: String) -> String {
        var value = simplified(text).lowercased()
        value = value.replacingOccurrences(
            of: #"\b(feat|ft|featuring)\b\.?"#, with: " ",
            options: .regularExpression)
        let kept = value.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
                || (0x4E00...0x9FFF).contains($0.value)
        }
        return String(String.UnicodeScalarView(kept))
    }

    static func simplified(_ text: String) -> String {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, "Hant-Hans" as CFString, false)
        return mutable as String
    }

    private static let markers: [(String, [String])] = [
        ("live", ["live", "现场", "演唱会"]),
        ("remaster", ["remaster", "重制"]),
        ("instrumental", ["instrumental", "伴奏", "纯音乐", "offvocal"]),
        ("remix", ["remix", "混音"]),
        ("acoustic", ["acoustic", "不插电"]),
        ("cover", ["cover", "翻唱"]),
        ("demo", ["demo", "试听版"]),
        ("sped", ["spedup", "加速版"]),
        ("slowed", ["slowed", "降速版"]),
        ("karaoke", ["karaoke", "卡拉ok"]),
    ]

    static func markerSet(title: String, album: String) -> Set<String> {
        let haystack = normalize(title + " " + album)
        var found: Set<String> = []
        for (name, words) in markers where words.contains(where: { haystack.contains(normalize($0)) }) {
            found.insert(name)
        }
        return found
    }

    static func splitArtists(_ artist: String) -> [String] {
        var value = artist
        for separator in ["/", "、", "&", ",", "，", " x ", " X ", " with ", " feat. ", " ft. "] {
            value = value.replacingOccurrences(of: separator, with: "\u{1}")
        }
        return value.split(separator: "\u{1}")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Score for a verified candidate, nil for a different
    /// recording. Higher is closer.
    static func score(source: SourceSong, candidate: CatalogSong) -> Int? {
        guard normalize(source.title) == normalize(candidate.title),
              !normalize(source.title).isEmpty else { return nil }
        guard markerSet(title: source.title, album: source.album)
                == markerSet(title: candidate.title, album: candidate.album)
        else { return nil }
        let wantArtists = splitArtists(source.artist).map(normalize).filter { !$0.isEmpty }
        let gotArtists = splitArtists(candidate.artist).map(normalize).filter { !$0.isEmpty }
        guard let wantLead = wantArtists.first, let gotLead = gotArtists.first,
              wantLead == gotLead,
              wantArtists.allSatisfy({ gotArtists.contains($0) })
        else { return nil }
        var score = 100
        if source.durationMS > 0, candidate.durationMS > 0 {
            let diff = abs(source.durationMS - candidate.durationMS)
            guard diff <= 3_000 else { return nil }
            score += max(0, 30 - diff / 100)
        } else if source.album.isEmpty || candidate.album.isEmpty {
            // No length and no album to check against: title
            // and artist alone cannot tell two cuts apart.
            return nil
        }
        if !source.album.isEmpty, !candidate.album.isEmpty {
            let want = normalize(source.album), got = normalize(candidate.album)
            if want == got {
                score += 20
            } else if want.contains(got) || got.contains(want) {
                score += 8
            } else {
                return nil
            }
        }
        if Set(wantArtists) == Set(gotArtists) { score += 10 }
        return score
    }

    /// Best verified candidate, or nil when nothing verifies
    /// or two different albums tie at the top (ambiguous:
    /// leave it for a manual pick instead of guessing).
    static func best(source: SourceSong, candidates: [CatalogSong]) -> CatalogSong? {
        let verified = candidates.compactMap { candidate -> (CatalogSong, Int)? in
            score(source: source, candidate: candidate).map { (candidate, $0) }
        }.sorted { $0.1 > $1.1 }
        guard let top = verified.first else { return nil }
        if verified.count > 1, verified[1].1 == top.1,
           normalize(verified[1].0.album) != normalize(top.0.album) {
            return nil
        }
        return top.0
    }
}

/// Apple Music through MusicKit. Creating a playlist needs
/// authorization, a subscription and the MusicKit
/// entitlement, which a self-signed install may strip;
/// failures say so instead of failing silently.
@MainActor
final class AppleMusicService: ObservableObject {
    @Published var statusText = "未授权"
    @Published var authorized = false
    @Published var canCreate = false

    private var songsByID: [String: MusicKit.Song] = [:]

    func refreshStatus() async {
        switch MusicAuthorization.currentStatus {
        case .authorized:
            authorized = true
            await refreshSubscription()
        case .denied:
            authorized = false
            statusText = "已拒绝（到系统设置里打开媒体与 Apple Music 权限）"
        case .restricted:
            authorized = false
            statusText = "受限制（家长控制/企业策略）"
        case .notDetermined:
            authorized = false
            statusText = "未授权"
        @unknown default:
            authorized = false
            statusText = "未知状态"
        }
    }

    func requestAuthorization() async {
        let status = await MusicAuthorization.request()
        guard status == .authorized else {
            await refreshStatus()
            return
        }
        authorized = true
        await refreshSubscription()
    }

    private func refreshSubscription() async {
        do {
            let subscription = try await MusicSubscription.current
            canCreate = subscription.canPlayCatalogContent
            statusText = canCreate
                ? "已授权，有订阅，可以建歌单"
                : "已授权，但没有 Apple Music 订阅，建不了歌单"
        } catch {
            canCreate = false
            statusText = "授权成功但读不到订阅状态：\(error.localizedDescription)。自签安装可能缺 MusicKit entitlement"
        }
    }

    func search(_ term: String) async throws -> [CatalogSong] {
        var request = MusicCatalogSearchRequest(term: term, types: [MusicKit.Song.self])
        request.limit = 25
        let response = try await request.response()
        return response.songs.map { song in
            songsByID[song.id.rawValue] = song
            return CatalogSong(
                id: song.id.rawValue, title: song.title, artist: song.artistName,
                album: song.albumTitle ?? "",
                durationMS: song.duration.map { Int($0 * 1000) } ?? 0,
                cover: song.artwork?.url(width: 200, height: 200))
        }
    }

    func match(_ source: SourceSong) async -> CatalogSong? {
        let lead = Matcher.splitArtists(source.artist).first ?? source.artist
        var terms = ["\(source.title) \(lead)", source.title]
        let simple = Matcher.simplified(source.title)
        if simple != source.title { terms.insert("\(simple) \(lead)", at: 0) }
        for term in terms {
            guard let candidates = try? await search(term),
                  let hit = Matcher.best(source: source, candidates: candidates)
            else { continue }
            return hit
        }
        return nil
    }

    /// Create the playlist, then add songs one by one
    /// (MusicKit has no batch add), counting real successes
    /// and failures instead of reporting the whole batch.
    func createPlaylist(name: String, songIDs: [String],
                        progress: @escaping (Int, Int) -> Void) async throws -> (added: Int, failed: Int) {
        let playlist = try await MusicLibrary.shared.createPlaylist(name: name)
        var added = 0, failed = 0
        for (index, id) in songIDs.enumerated() {
            if let song = songsByID[id] {
                do {
                    _ = try await MusicLibrary.shared.add(song, to: playlist)
                    added += 1
                } catch {
                    failed += 1
                }
            } else {
                failed += 1
            }
            progress(index + 1, songIDs.count)
        }
        return (added, failed)
    }
}
