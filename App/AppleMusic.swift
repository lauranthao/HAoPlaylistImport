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

/// Tiered same-recording verdict. Tier 1 is the old strict
/// rule (title, version markers, every artist, length
/// within three seconds, album agreeing). Tier 2 keeps
/// title, version markers and the lead artist, widens the
/// length window to five seconds and stops requiring the
/// album to agree: the same recording routinely sits on a
/// single, a deluxe edition and a compilation under
/// different album names, and the old album veto rejected
/// nearly everything. Tier 3 covers sources with no length:
/// title, markers, lead and an agreeing album. Version
/// markers must agree at every tier, so a live/remix/
/// instrumental cut never substitutes for the studio cut.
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

    /// Title with featuring credits removed: catalog titles
    /// carry "(feat. X)" where the source title does not,
    /// and that alone used to fail the equality check.
    static func coreTitle(_ title: String) -> String {
        var value = title
        value = value.replacingOccurrences(
            of: #"[\(\[（【][^\)\]）】]*\b(feat|ft|featuring)\b[^\)\]）】]*[\)\]）】]"#,
            with: " ", options: [.regularExpression, .caseInsensitive])
        value = value.replacingOccurrences(
            of: #"\b(feat|ft|featuring)\b\.?\s+.*$"#,
            with: " ", options: [.regularExpression, .caseInsensitive])
        return normalize(value)
    }

    private static let markers: [(String, [String])] = [
        ("live", ["live", "现场", "演唱会"]),
        ("remaster", ["remaster", "remastered", "重制"]),
        ("instrumental", ["instrumental", "伴奏", "纯音乐", "off vocal"]),
        ("remix", ["remix", "混音"]),
        ("acoustic", ["acoustic", "不插电"]),
        ("cover", ["cover", "翻唱"]),
        ("demo", ["demo", "试听版"]),
        ("sped", ["sped up", "加速版"]),
        ("slowed", ["slowed", "降速版"]),
        ("karaoke", ["karaoke", "卡拉ok"]),
        ("rerecorded", ["re-recorded", "重录"]),
    ]

    /// Latin markers match on word boundaries only: the old
    /// substring test read "Alive" as live and "Discover"
    /// as a cover, vetoing ordinary studio cuts.
    static func markerSet(title: String, album: String) -> Set<String> {
        let haystack = simplified(title + " " + album).lowercased()
        var found: Set<String> = []
        for (name, words) in markers {
            for word in words {
                if word.unicodeScalars.allSatisfy({ $0.value < 128 }) {
                    let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
                    if haystack.range(of: pattern, options: .regularExpression) != nil {
                        found.insert(name)
                    }
                } else if haystack.contains(word) {
                    found.insert(name)
                }
            }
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

    private static func albumCore(_ album: String) -> String {
        var value = normalize(album)
        for suffix in ["single", "ep"] where value.hasSuffix(suffix) && value.count > suffix.count + 1 {
            value = String(value.dropLast(suffix.count))
        }
        return value
    }

    private static func albumAgrees(_ source: String, _ candidate: String) -> Bool {
        let want = albumCore(source), got = albumCore(candidate)
        guard !want.isEmpty, !got.isEmpty else { return false }
        return want == got || want.contains(got) || got.contains(want)
    }

    /// An artist counts as present when a credited name
    /// matches, or when the whole credit string contains it
    /// ("Andrew Tan 陈势安" style bilingual credits).
    private static func present(_ artist: String, in gotArtists: [String], raw: String) -> Bool {
        gotArtists.contains(artist) || (artist.count >= 2 && raw.contains(artist))
    }

    /// (tier, score) for a verified candidate, nil for a
    /// different recording. Lower tier is stricter; higher
    /// score is closer within the tier.
    static func verdict(source: SourceSong, candidate: CatalogSong) -> (tier: Int, score: Int)? {
        let wantTitle = coreTitle(source.title)
        guard !wantTitle.isEmpty, wantTitle == coreTitle(candidate.title) else { return nil }
        guard markerSet(title: source.title, album: source.album)
                == markerSet(title: candidate.title, album: candidate.album)
        else { return nil }
        let wantArtists = splitArtists(source.artist).map(normalize).filter { !$0.isEmpty }
        let gotArtists = splitArtists(candidate.artist).map(normalize).filter { !$0.isEmpty }
        let gotRaw = normalize(candidate.artist)
        guard let wantLead = wantArtists.first,
              present(wantLead, in: gotArtists, raw: gotRaw) else { return nil }
        let leadExact = gotArtists.first == wantLead
        let allPresent = wantArtists.allSatisfy { present($0, in: gotArtists, raw: gotRaw) }
        let albumOK = albumAgrees(source.album, candidate.album)
        var score = 100
        if albumOK { score += 20 }
        if Set(wantArtists) == Set(gotArtists) { score += 10 }
        if source.durationMS > 0, candidate.durationMS > 0 {
            let diff = abs(source.durationMS - candidate.durationMS)
            score += max(0, 30 - diff / 200)
            if diff <= 3_000, leadExact, allPresent, albumOK || source.album.isEmpty || candidate.album.isEmpty {
                return (1, score)
            }
            if diff <= 5_000 { return (2, score) }
            return nil
        }
        // No length on one side: title, markers, lead and an
        // agreeing album are the only evidence available.
        if albumOK { return (3, score) }
        return nil
    }

    /// Best verified candidate across every search term.
    /// A tier-1 tie between different albums stays ambiguous
    /// (manual pick); lower tiers already pin the recording
    /// by length and markers, so the closest one wins.
    static func best(source: SourceSong, candidates: [CatalogSong]) -> (song: CatalogSong, tier: Int)? {
        let verified = candidates.compactMap { candidate -> (CatalogSong, Int, Int)? in
            verdict(source: source, candidate: candidate).map { (candidate, $0.tier, $0.score) }
        }.sorted { ($0.1, -$0.2) < ($1.1, -$1.2) }
        guard let top = verified.first else { return nil }
        if top.1 == 1, verified.count > 1, verified[1].1 == 1, verified[1].2 == top.2,
           albumCore(verified[1].0.album) != albumCore(top.0.album) {
            return nil
        }
        return (top.0, top.1)
    }
}

enum MatchOutcome {
    case matched(CatalogSong, tier: Int)
    case unmatched
    /// Search itself failed; this is not "not in catalog"
    /// and must never be reported as unmatched.
    case failed(String)
}

/// Apple Music through MusicKit. Creating a playlist needs
/// authorization, a subscription and the MusicKit
/// entitlement, which a self-signed install may strip.
/// Catalog search then fails for every song; build 1
/// swallowed that error and reported 1510 songs as simply
/// unmatched. Search failures now surface with the real
/// error, and matching falls back to the public catalog
/// search (same track ids) so the preview still works;
/// creating the playlist still goes through MusicKit and
/// reports its own failure honestly.
@MainActor
final class AppleMusicService: ObservableObject {
    @Published var statusText = "未授权"
    @Published var authorized = false
    @Published var canCreate = false
    @Published var searchNote = ""

    private var songsByID: [String: MusicKit.Song] = [:]
    private var useFallbackSearch = false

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
            statusText = "授权成功但读不到订阅状态：\(Self.describe(error))。自签安装可能缺 MusicKit entitlement"
        }
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(error.localizedDescription)（\(ns.domain) \(ns.code)）"
    }

    private func searchMusicKit(_ term: String) async throws -> [CatalogSong] {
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

    /// Public catalog search, no entitlement needed. Track
    /// ids are the same ids MusicKit uses, so a matched
    /// song can still be fetched and added through MusicKit.
    private func searchPublicCatalog(_ term: String) async throws -> [CatalogSong] {
        for country in ["CN", "TW"] {
            var components = URLComponents(string: "https://itunes.apple.com/search")!
            components.queryItems = [
                URLQueryItem(name: "term", value: term),
                URLQueryItem(name: "media", value: "music"),
                URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "limit", value: "25"),
                URLQueryItem(name: "country", value: country),
            ]
            let data = try await Net.data(components.url!)
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { continue }
            let songs = Net.list(root["results"]).compactMap { item -> CatalogSong? in
                let id = Net.str(item["trackId"])
                guard !id.isEmpty, Net.str(item["kind"]) == "song" else { return nil }
                let cover = Net.str(item["artworkUrl100"])
                return CatalogSong(
                    id: id, title: Net.str(item["trackName"]),
                    artist: Net.str(item["artistName"]),
                    album: Net.str(item["collectionName"]),
                    durationMS: Net.int(item["trackTimeMillis"]),
                    cover: cover.isEmpty ? nil : URL(string: cover))
            }
            if !songs.isEmpty { return songs }
        }
        return []
    }

    /// One search, with the fallback latched on once
    /// MusicKit search proves broken, so a 1510-song run
    /// does not pay the failure 1510 times.
    func search(_ term: String) async throws -> [CatalogSong] {
        if useFallbackSearch { return try await searchPublicCatalog(term) }
        do {
            return try await searchMusicKit(term)
        } catch {
            let musicKitError = error
            do {
                let songs = try await searchPublicCatalog(term)
                useFallbackSearch = true
                searchNote = "MusicKit 曲库搜索失败（\(Self.describe(musicKitError))），已切到公开曲库搜索匹配；建歌单仍走 MusicKit，可能失败"
                return songs
            } catch {
                throw ImportError.message(
                    "曲库搜索失败：\(Self.describe(musicKitError))；公开搜索也失败：\(Self.describe(error))")
            }
        }
    }

    func match(_ source: SourceSong) async -> MatchOutcome {
        let lead = Matcher.splitArtists(source.artist).first ?? source.artist
        var terms: [String] = []
        for term in ["\(source.title) \(lead)",
                     "\(Matcher.simplified(source.title)) \(Matcher.simplified(lead))",
                     source.title] where !terms.contains(term) {
            terms.append(term)
        }
        var candidates: [CatalogSong] = []
        var seen: Set<String> = []
        var lastError: String?
        var searched = false
        for term in terms {
            do {
                let found = try await search(term)
                searched = true
                for song in found where seen.insert(song.id).inserted {
                    candidates.append(song)
                }
                if let hit = Matcher.best(source: source, candidates: candidates),
                   hit.tier == 1 {
                    return .matched(hit.song, tier: 1)
                }
            } catch {
                lastError = (error as? LocalizedError)?.errorDescription
                    ?? Self.describe(error)
                // One retry after a pause covers rate limits.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let found = try? await search(term) {
                    searched = true
                    for song in found where seen.insert(song.id).inserted {
                        candidates.append(song)
                    }
                }
            }
        }
        if let hit = Matcher.best(source: source, candidates: candidates) {
            return .matched(hit.song, tier: hit.tier)
        }
        if !searched, let lastError { return .failed(lastError) }
        return .unmatched
    }

    /// Create the playlist, then add songs one by one
    /// (MusicKit has no batch add), counting real successes
    /// and failures instead of reporting the whole batch.
    /// Songs matched through the public search are fetched
    /// by id first.
    func createPlaylist(name: String, songIDs: [String],
                        progress: @escaping (Int, Int) -> Void) async throws -> (added: Int, failed: Int) {
        let playlist = try await MusicLibrary.shared.createPlaylist(name: name)
        var added = 0, failed = 0
        for (index, id) in songIDs.enumerated() {
            var song = songsByID[id]
            if song == nil {
                let request = MusicCatalogResourceRequest<MusicKit.Song>(
                    matching: \.id, equalTo: MusicItemID(id))
                song = (try? await request.response())?.items.first
                if let song { songsByID[id] = song }
            }
            if let song {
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
