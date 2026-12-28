import Foundation
import MediaPlayer
import MusicKit
import StoreKit

struct CatalogSong: Identifiable, Equatable, Codable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var durationMS: Int
    var cover: URL?
    /// Storefronts this exact id was found in (CN/TW/...).
    var storefronts: [String] = []
    /// Same recording under other storefront ids. Catalog
    /// ids can differ per region and an id from another
    /// region may not resolve in the user's storefront, so
    /// playlist creation tries these too.
    var alternateIDs: [String] = []
    /// Region -> id for this recording, so the account
    /// region's own id can be picked for adding.
    var idsByStorefront: [String: String] = [:]
    var streamable = true

    var recordingKey: String {
        [Matcher.coreTitle(title), Matcher.normalize(artist),
         Matcher.normalize(album), String(durationMS / 1000)]
            .joined(separator: "|")
    }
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

    static func traditional(_ text: String) -> String {
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable, nil, "Hans-Hant" as CFString, false)
        return mutable as String
    }

    /// Title with every bracketed suffix dropped, for
    /// searching only: "(feat. X)", "（电影主题曲）" and
    /// friends routinely keep catalog search from finding
    /// the song at all. Matching still uses the full title
    /// and its version markers.
    static func strippedTitle(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"\s*[\(\[（【][^\)\]）】]*[\)\]）】]"#,
            with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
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

    /// 0-100 match score shown per song: title 40, lead
    /// artist 20, full artist set 10, album 15, length 15
    /// scaled by how close the lengths are.
    static func score(source: SourceSong, candidate: CatalogSong) -> Int {
        var value = 0
        if coreTitle(source.title) == coreTitle(candidate.title),
           !coreTitle(source.title).isEmpty { value += 40 }
        let want = splitArtists(source.artist).map(normalize).filter { !$0.isEmpty }
        let got = splitArtists(candidate.artist).map(normalize).filter { !$0.isEmpty }
        let raw = normalize(candidate.artist)
        if let lead = want.first, present(lead, in: got, raw: raw) { value += 20 }
        if !want.isEmpty, want.allSatisfy({ present($0, in: got, raw: raw) }) { value += 10 }
        if albumAgrees(source.album, candidate.album) { value += 15 }
        if source.durationMS > 0, candidate.durationMS > 0 {
            let diff = abs(source.durationMS - candidate.durationMS)
            value += max(0, 15 - diff * 15 / 5_000)
        } else if albumAgrees(source.album, candidate.album) {
            value += 8
        }
        return min(value, 100)
    }

    /// Best verified candidate across every search term.
    /// A tier-1 tie between different albums stays ambiguous
    /// (manual pick); lower tiers already pin the recording
    /// by length and markers, so the closest one wins.
    static func best(source: SourceSong, candidates: [CatalogSong]) -> (song: CatalogSong, tier: Int, score: Int)? {
        // A non-streamable hit cannot be added to a
        // playlist; only fall back to it when nothing
        // streamable verified (diagnose explains then).
        let pool = candidates.contains { $0.streamable }
            ? candidates.filter { $0.streamable } : candidates
        let verified = pool.compactMap { candidate -> (CatalogSong, Int, Int)? in
            verdict(source: source, candidate: candidate).map { (candidate, $0.tier, $0.score) }
        }.sorted { ($0.1, -$0.2) < ($1.1, -$1.2) }
        guard let top = verified.first else { return nil }
        if top.1 == 1, verified.count > 1, verified[1].1 == 1, verified[1].2 == top.2,
           albumCore(verified[1].0.album) != albumCore(top.0.album) {
            return nil
        }
        return (top.0, top.1, score(source: source, candidate: top.0))
    }
}

extension Matcher {
    /// Why nothing verified, in words the user can act on.
    /// "Not in catalog" and "only wrong versions exist"
    /// used to look identical in the list.
    static func diagnose(source: SourceSong, candidates: [CatalogSong]) -> String {
        guard !candidates.isEmpty else { return "曲库无：各区都没搜到" }
        let wantTitle = coreTitle(source.title)
        let sameTitle = candidates.filter { coreTitle($0.title) == wantTitle }
        guard !sameTitle.isEmpty else { return "曲库无同名歌" }
        let wantMarkers = markerSet(title: source.title, album: source.album)
        let sameVersion = sameTitle.filter {
            markerSet(title: $0.title, album: $0.album) == wantMarkers
        }
        guard !sameVersion.isEmpty else { return "版本不符：只有现场/伴奏/重制等其他版本" }
        let wantArtists = splitArtists(source.artist).map(normalize).filter { !$0.isEmpty }
        guard let wantLead = wantArtists.first else { return "源歌手为空，无法核对" }
        let sameArtist = sameVersion.filter {
            present(wantLead, in: splitArtists($0.artist).map(normalize),
                    raw: normalize($0.artist))
        }
        guard !sameArtist.isEmpty else { return "歌手对不上：同名歌不是这个歌手" }
        if sameArtist.allSatisfy({ !$0.streamable }) {
            return "曲库有但不可播，加入不了歌单"
        }
        if source.durationMS > 0 {
            let diffs = sameArtist.filter { $0.durationMS > 0 }
                .map { abs(source.durationMS - $0.durationMS) }
            if let closest = diffs.min(), closest > 5_000 {
                return "时长不符：最接近的差 \(closest / 1000) 秒，疑似不同版本"
            }
            if diffs.isEmpty, !sameArtist.contains(where: { albumAgrees(source.album, $0.album) }) {
                return "专辑对不上且曲库无时长，证据不够"
            }
        } else if !sameArtist.contains(where: { albumAgrees(source.album, $0.album) }) {
            return "专辑对不上且源无时长，证据不够"
        }
        return "同名同歌手有多版，拿不准是哪版，点一行手动选"
    }
}

enum MatchOutcome {
    case matched(CatalogSong, tier: Int, score: Int)
    case unmatched(reason: String)
    /// Search itself failed; this is not "not in catalog"
    /// and must never be reported as unmatched.
    case failed(String)
    /// User pressed stop; not a failure, not unmatched.
    case cancelled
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
                ? "已授权，可建歌单"
                : "已授权，但没有 Apple Music 订阅，建不了歌单"
        } catch {
            canCreate = false
            statusText = "已授权，订阅状态暂时读不到，稍后再试"
        }
    }

    /// Short diagnostic tail (domain + code) appended to
    /// human messages: build 9 swallowed the real error
    /// behind "建歌单没成功，稍后再试", leaving nothing to
    /// diagnose from a screenshot.
    static func diagnostic(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }

    /// Plain-language error for the UI, with the diagnostic
    /// tail kept so a screenshot still identifies the cause.
    static func describe(_ error: Error) -> String {
        let text = error.localizedDescription
        let tail = "（\(diagnostic(error))）"
        if text.contains("MusicToken") || text.contains("developer token") {
            return "当前签名用不了曲库直连\(tail)"
        }
        if (error as? URLError) != nil { return "网络连不上\(tail)" }
        return text.contains(tail) ? text : "\(text)\(tail)"
    }

    /// Classic cloud-library authorization for the media
    /// library route: MPMediaLibrary authorization alone
    /// does not grant adding catalog songs to the user's
    /// cloud library; SKCloudServiceController does, and
    /// its capability check says whether this account may
    /// add at all (subscription + Sync Library). Returns a
    /// human note when something is missing, nil when the
    /// account can add. Callers still try the other routes;
    /// the note only joins the final error.
    static func cloudLibraryNote() async -> String? {
        let status = await withCheckedContinuation { continuation in
            SKCloudServiceController.requestAuthorization {
                continuation.resume(returning: $0)
            }
        }
        guard status == .authorized else {
            return "云端资料库没授权（状态 \(status.rawValue)），到系统设置里打开媒体与 Apple Music 权限"
        }
        let result: (SKCloudServiceCapability, Error?) =
            await withCheckedContinuation { continuation in
                SKCloudServiceController().requestCapabilities { capabilities, error in
                    continuation.resume(returning: (capabilities, error))
                }
            }
        if let error = result.1 {
            return "云端资料库权限读不到：\(describe(error))"
        }
        guard result.0.contains(.addToCloudMusicLibrary) else {
            return "账号没有加入云端资料库的权限（检查 Apple Music 订阅和同步资料库是否打开）"
        }
        return nil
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
                cover: song.artwork?.url(width: 200, height: 200),
                storefronts: [Self.preferredStorefront],
                idsByStorefront: [Self.preferredStorefront: song.id.rawValue])
        }
    }

    /// Chinese-language catalogs first, then the big
    /// international ones. A song missing from CN is often
    /// in TW/HK (and vice versa); build 2 stopped at the
    /// first region that returned anything, so a CN result
    /// full of wrong versions hid the right TW one.
    /// Account storefront first: a US account can only add
    /// US catalog ids, so US is searched and resolved
    /// before any other region. Other regions only help
    /// discover the recording; their ids are swapped for
    /// the account region's id before adding.
    static var preferredStorefront: String {
        (SKPaymentQueue.default().storefront?.countryCode ?? "US").uppercased()
    }
    static var storefrontName: String {
        switch preferredStorefront {
        case "US": return "美区"
        case "CN": return "国区"
        case "TW": return "台区"
        case "HK": return "港区"
        case "JP": return "日区"
        case "SG": return "新加坡区"
        default: return "\(preferredStorefront) 区"
        }
    }
    static var allStorefronts: [String] {
        var ordered = [preferredStorefront]
        for country in ["US", "TW", "HK", "CN", "JP", "SG"]
        where !ordered.contains(country) { ordered.append(country) }
        return ordered
    }

    private static func fetchPublic(_ term: String, country: String) async throws -> [CatalogSong] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "country", value: country),
        ]
        let data = try await Net.data(components.url!)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [] }
        return Net.list(root["results"]).compactMap { item -> CatalogSong? in
            let id = Net.str(item["trackId"])
            guard !id.isEmpty, Net.str(item["kind"]) == "song" else { return nil }
            let cover = Net.str(item["artworkUrl100"])
            return CatalogSong(
                id: id, title: Net.str(item["trackName"]),
                artist: Net.str(item["artistName"]),
                album: Net.str(item["collectionName"]),
                durationMS: Net.int(item["trackTimeMillis"]),
                cover: cover.isEmpty ? nil : URL(string: cover),
                storefronts: [country],
                idsByStorefront: [country: id],
                streamable: (item["isStreamable"] as? Bool) ?? true)
        }
    }

    /// Merge one batch into the candidate pool: same id
    /// unions its storefronts; same recording under a
    /// different regional id becomes an alternate id.
    static func merge(_ batch: [CatalogSong], into pool: inout [CatalogSong]) {
        for song in batch {
            if let index = pool.firstIndex(where: { $0.id == song.id }) {
                for (country, id) in song.idsByStorefront {
                    pool[index].idsByStorefront[country] = id
                }
                for country in song.storefronts
                where !pool[index].storefronts.contains(country) {
                    pool[index].storefronts.append(country)
                }
            } else if let index = pool.firstIndex(where: {
                $0.recordingKey == song.recordingKey
            }) {
                for (country, id) in song.idsByStorefront {
                    pool[index].idsByStorefront[country] = id
                }
                if !pool[index].alternateIDs.contains(song.id) {
                    pool[index].alternateIDs.append(song.id)
                }
                for country in song.storefronts
                where !pool[index].storefronts.contains(country) {
                    pool[index].storefronts.append(country)
                }
            } else {
                pool.append(song)
            }
        }
    }

    /// Public catalog search, one region at a time.
    /// Regions are tried in order and the caller stops as
    /// soon as a recording verifies: most songs resolve in
    /// CN alone, and firing all six regions for every song
    /// of a 1510-song list would hit catalog rate limits
    /// long before finishing.
    private func searchPublicCatalog(_ term: String,
                                     country: String) async throws -> [CatalogSong] {
        try await Self.fetchPublic(term, country: country)
    }

    /// Search one region. MusicKit searches the user's own
    /// storefront only, so while it works the region is
    /// ignored and later regions are skipped by the caller.
    /// Once MusicKit search proves broken the fallback
    /// latches on, so a 1510-song run does not pay the
    /// failure 1510 times.
    func search(_ term: String, country: String) async throws -> [CatalogSong] {
        if useFallbackSearch {
            return try await searchPublicCatalog(term, country: country)
        }
        do {
            return try await searchMusicKit(term)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            let musicKitError = error
            do {
                let songs = try await searchPublicCatalog(term, country: country)
                useFallbackSearch = true
                searchNote = "曲库走公开搜索，\(Self.storefrontName)优先"
                return songs
            } catch {
                throw ImportError.message("曲库搜索暂时连不上，检查网络后再试")
            }
        }
    }

    /// Manual search: every region merged, one song at a
    /// time so the extra requests are cheap.
    func search(_ term: String) async throws -> [CatalogSong] {
        var pool: [CatalogSong] = []
        var lastError: Error?
        var anySuccess = false
        for country in Self.allStorefronts {
            if Task.isCancelled { throw CancellationError() }
            do {
                let found = try await search(term, country: country)
                anySuccess = true
                Self.merge(found, into: &pool)
                // MusicKit already searched the user's own
                // storefront; other regions add nothing.
                if !useFallbackSearch { break }
            } catch {
                lastError = error
            }
        }
        if !anySuccess, let lastError { throw lastError }
        return pool
    }

    /// Query variants, most precise first: original,
    /// simplified, traditional, bracket-stripped, then
    /// title-only. Catalog titles/artists differ in script
    /// and suffixes per region, so one spelling misses a
    /// lot of songs that are actually there.
    static func queryTerms(_ source: SourceSong) -> [String] {
        let lead = Matcher.splitArtists(source.artist).first ?? source.artist
        let stripped = Matcher.strippedTitle(source.title)
        var terms: [String] = []
        for term in ["\(source.title) \(lead)",
                     "\(Matcher.simplified(source.title)) \(Matcher.simplified(lead))",
                     "\(Matcher.traditional(source.title)) \(Matcher.traditional(lead))",
                     "\(stripped) \(lead)",
                     "\(Matcher.simplified(stripped)) \(Matcher.simplified(lead))",
                     source.title,
                     stripped] {
            let cleaned = term.trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty, !terms.contains(cleaned) { terms.append(cleaned) }
        }
        return terms
    }

    func match(_ source: SourceSong, minScore: Int = 0) async -> MatchOutcome {
        let terms = Self.queryTerms(source)
        var candidates: [CatalogSong] = []
        var lastError: String?
        var searched = false

        // Phase 1: best term across the Chinese catalogs.
        // Phase 2: remaining spelling variants, same regions.
        // Phase 3: best terms across US/JP/SG for songs only
        // released there. Regions and variants are tried one
        // at a time and stop as soon as a tier-1/2 recording
        // verifies, so easy songs cost one request and only
        // hard ones pay for the rest.
        let phases: [(terms: [String], countries: [String])] = [
            (Array(terms.prefix(1)), Self.allStorefronts),
            (Array(terms.dropFirst()), Self.allStorefronts),
        ]
        for phase in phases {
            for term in phase.terms {
                for country in phase.countries {
                    if Task.isCancelled { return .cancelled }
                    do {
                        let found = try await search(term, country: country)
                        searched = true
                        Self.merge(found, into: &candidates)
                    } catch {
                        if Task.isCancelled { return .cancelled }
                        lastError = (error as? LocalizedError)?.errorDescription
                            ?? Self.describe(error)
                        // One retry after a pause covers rate limits.
                        do {
                            try await Task.sleep(nanoseconds: 1_000_000_000)
                        } catch { return .cancelled }
                        if Task.isCancelled { return .cancelled }
                        if let found = try? await search(term, country: country) {
                            searched = true
                            Self.merge(found, into: &candidates)
                        }
                    }
                    if let hit = Matcher.best(source: source, candidates: candidates),
                       hit.tier <= 2, hit.score >= minScore {
                        return .matched(hit.song, tier: hit.tier, score: hit.score)
                    }
                    // MusicKit searched the user's storefront;
                    // remaining regions would repeat it.
                    if !useFallbackSearch { break }
                }
            }
        }
        if let hit = Matcher.best(source: source, candidates: candidates) {
            guard hit.score >= minScore else {
                return .unmatched(reason: "匹配分 \(hit.score) 低于最低 \(minScore)，未自动对上（可手动选）")
            }
            return .matched(hit.song, tier: hit.tier, score: hit.score)
        }
        if !searched, let lastError { return .failed(lastError) }
        return .unmatched(reason: Matcher.diagnose(source: source, candidates: candidates))
    }

    /// Fetch one catalog song in the user's own storefront,
    /// keeping the real error. Build 2 swallowed every
    /// failure here and in add(), so 23 matched songs all
    /// failed to join the playlist with no reason shown:
    /// playlist creation itself succeeded, proving
    /// authorization and subscription were fine, while the
    /// per-song route (cross-region id lookup, then add)
    /// broke silently.
    private func fetchSong(id: String) async -> (song: MusicKit.Song?, error: String?) {
        if let song = songsByID[id] { return (song, nil) }
        let request = MusicCatalogResourceRequest<MusicKit.Song>(
            matching: \.id, equalTo: MusicItemID(id))
        do {
            let song = try await request.response().items.first
            if let song { songsByID[id] = song }
            return (song, song == nil ? "自己账号区曲库没有这首" : nil)
        } catch {
            return (nil, "自己账号区取歌失败：\(Self.describe(error))")
        }
    }

    /// Human category plus the raw error, always. A bare
    /// count of failures tells the user nothing.
    static func categorize(_ error: Error, stage: String) -> String {
        var kind = stage
        if let libraryError = error as? MusicLibrary.Error {
            switch libraryError {
            case .permissionDenied: kind = "\(stage)：没权限"
            case .unableToAddItem: kind = "\(stage)：加不进资料库"
            case .itemAlreadyAdded: kind = "\(stage)：已在资料库"
            case .playlistNotInLibrary: kind = "\(stage)：歌单还没同步好"
            case .addToPlaylistFailed: kind = "\(stage)：加入歌单被拒"
            case .createPlaylistFailed: kind = "\(stage)：建歌单被拒"
            case .editPlaylistFailed: kind = "\(stage)：编辑歌单被拒"
            case .unknown: kind = "\(stage)：系统没给原因"
            @unknown default: kind = "\(stage)：资料库错误"
            }
        }
        return "\(kind)（\(diagnostic(error))）"
    }

    /// Resolve a matched song to a MusicKit song in the
    /// user's own storefront: cached search hit, then each
    /// regional id, then an own-storefront re-search that
    /// must re-verify with the same matcher.
    private func resolveSong(source: SourceSong,
                             matched: CatalogSong) async -> (song: MusicKit.Song?, error: String?) {
        var errors: [String] = []
        for id in [matched.id] + matched.alternateIDs {
            let fetched = await fetchSong(id: id)
            if let song = fetched.song { return (song, nil) }
            if let error = fetched.error { errors.append(error) }
        }
        var pool: [CatalogSong] = []
        for term in Self.queryTerms(source).prefix(3) {
            do {
                Self.merge(try await searchMusicKit(term), into: &pool)
            } catch {
                errors.append("自己账号区搜索失败：\(Self.describe(error))")
                break
            }
            if Matcher.best(source: source, candidates: pool) != nil { break }
        }
        if let hit = Matcher.best(source: source, candidates: pool) {
            let fetched = await fetchSong(id: hit.song.id)
            if let song = fetched.song { return (song, nil) }
            if let error = fetched.error { errors.append(error) }
        } else if !pool.isEmpty {
            errors.append("自己账号区曲库搜到同名歌但核对不上同一版")
        }
        return (nil, errors.first ?? "自己账号区曲库找不到这首")
    }

    /// Add one song, with the library-first fallback:
    /// catalog songs sometimes refuse a direct playlist add
    /// until they sit in the user's library. Already-added
    /// is success, not failure.
    private func addSong(_ song: MusicKit.Song,
                         to playlist: MusicKit.Playlist) async -> String? {
        do {
            _ = try await MusicLibrary.shared.add(song, to: playlist)
            return nil
        } catch {
            let firstError = Self.categorize(error, stage: "加入歌单")
            do {
                try await MusicLibrary.shared.add(song)
            } catch let libraryError as MusicLibrary.Error
                where libraryError == .itemAlreadyAdded {
                // Already in the library: fall through to retry.
            } catch {
                return "\(firstError)；先加资料库也失败：\(Self.categorize(error, stage: "加资料库"))"
            }
            do {
                _ = try await MusicLibrary.shared.add(song, to: playlist)
                return nil
            } catch {
                // One delayed retry covers a just-created
                // playlist not yet visible to the library.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                do {
                    _ = try await MusicLibrary.shared.add(song, to: playlist)
                    return nil
                } catch {
                    return Self.categorize(error, stage: "加入歌单（先加资料库后重试仍失败）")
                }
            }
        }
    }

    struct CreateOutcome {
        var added = 0
        var failed = 0
        /// (reason, count, first song title) biggest first.
        var failures: [(reason: String, count: Int, example: String)] = []
        /// Item index -> failure reason, for marking rows.
        var failedItems: [Int: String] = [:]
        /// Route note worth telling the user (an empty
        /// playlist left behind, songs added to the existing
        /// same-name playlist, ...).
        var note = ""
    }


    /// Account-region catalog id for a matched song: known
    /// regional id first, else a public search in the
    /// account region re-verified by the same matcher.
    /// A TW/HK id cannot be added to a US account playlist.
    private func preferredID(source: SourceSong,
                             matched: CatalogSong) async -> (id: String?, error: String?) {
        let region = Self.preferredStorefront
        if let id = matched.idsByStorefront[region] { return (id, nil) }
        if matched.storefronts.contains(region) { return (matched.id, nil) }
        var pool: [CatalogSong] = []
        var lastError = ""
        for term in Self.queryTerms(source).prefix(3) {
            do {
                Self.merge(try await Self.fetchPublic(term, country: region), into: &pool)
            } catch {
                lastError = Self.describe(error)
            }
            if let hit = Matcher.best(source: source, candidates: pool) {
                return (hit.song.idsByStorefront[region] ?? hit.song.id, nil)
            }
        }
        return (nil, pool.isEmpty
            ? "\(region) 区曲库搜不到这首\(lastError.isEmpty ? "" : "（\(lastError)）")"
            : "\(region) 区曲库有同名歌但核对不上同一版")
    }

    /// Playlists currently in the library, for spotting the
    /// one a creation call just made (same-name playlists
    /// from earlier attempts must not be mistaken for it).
    private static func libraryPlaylists() -> [MPMediaPlaylist] {
        (MPMediaQuery.playlists().collections ?? [])
            .compactMap { $0 as? MPMediaPlaylist }
    }

    /// Add resolved store ids to a media-library playlist.
    /// Songs already in the playlist and duplicate ids in
    /// the source count as added, not re-added. Each add
    /// retries once after a pause (a just-created playlist
    /// is not always writable immediately). Failures keep
    /// the real error with its diagnostic tail.
    private func addItems(to playlist: MPMediaPlaylist,
                          resolved: [(index: Int, productID: String)],
                          total: Int,
                          progress: @escaping (Int, Int) -> Void)
        async -> (added: Int, failures: [(index: Int, reason: String)]) {
        let existing = Set(playlist.items.map { $0.playbackStoreID })
        var seen = Set<String>()
        var added = 0
        var failures: [(index: Int, reason: String)] = []
        for entry in resolved {
            if existing.contains(entry.productID)
                || !seen.insert(entry.productID).inserted {
                added += 1
            } else {
                var reason: String?
                for attempt in 0..<2 {
                    if attempt > 0 {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                    }
                    reason = await withCheckedContinuation { continuation in
                        playlist.addItem(withProductID: entry.productID) { error in
                            continuation.resume(returning: error.map {
                                "加入歌单被拒（\(Self.storefrontName)）：\(Self.describe($0))"
                            })
                        }
                    }
                    if reason == nil { break }
                }
                if let reason {
                    failures.append((entry.index, reason))
                } else {
                    added += 1
                }
            }
            progress(min(total, added + failures.count), total)
        }
        return (added, failures)
    }

    /// Create the playlist and add every matched song,
    /// trying each route that can work on a self-signed
    /// install, in order:
    /// 1. Media library: getPlaylist + addItem by store id
    ///    (needs media + cloud-library authorization).
    /// 2. MusicKit creates the empty playlist (this worked
    ///    even when catalog fetch did not), then the new
    ///    playlist is found in the media library and songs
    ///    go in by store id.
    /// 3. MusicKit per-song resolve + add, for installs
    ///    where catalog fetch works.
    /// 4. An existing same-name playlist, deduped.
    /// Build 9 fell from route 1 straight into per-song
    /// MusicKit resolve, which needs a developer token a
    /// self-signed install cannot get, so every song failed
    /// before any playlist existed and the UI showed only
    /// "建歌单没成功，稍后再试". Every route's real error is
    /// now kept and reported together when all fail.
    func createPlaylist(name: String,
                        items: [(source: SourceSong, matched: CatalogSong)],
                        progress: @escaping (Int, Int) -> Void) async throws -> CreateOutcome {
        let auth = await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard auth == .authorized else {
            throw ImportError.message("媒体库没授权，到系统设置里打开媒体与 Apple Music 权限")
        }
        let cloudNote = await Self.cloudLibraryNote()
        var outcome = CreateOutcome()
        var failureCounts: [String: (count: Int, example: String)] = [:]
        func recordFailure(index: Int, reason: String) {
            outcome.failed += 1
            outcome.failedItems[index] = reason
            var entry = failureCounts[reason] ?? (0, items[index].source.title)
            entry.count += 1
            failureCounts[reason] = entry
        }
        func finish() -> CreateOutcome {
            outcome.failures = failureCounts
                .map { (reason: $0.key, count: $0.value.count, example: $0.value.example) }
                .sorted { $0.count > $1.count }
            return outcome
        }
        var resolved: [(index: Int, productID: String)] = []
        for (index, item) in items.enumerated() {
            let result = await preferredID(source: item.source, matched: item.matched)
            if let id = result.id {
                resolved.append((index, id))
            } else {
                recordFailure(index: index,
                              reason: result.error ?? "\(Self.storefrontName)曲库找不到这首")
            }
            progress(index + 1, items.count)
        }
        guard !resolved.isEmpty else {
            let summary = failureCounts
                .map { "\($0.key)（\($0.value.count) 首）" }
                .joined(separator: "；")
            throw ImportError.message(
                "一首歌都没能在\(Self.storefrontName)曲库对上，没建歌单。\(summary)")
        }

        let preExisting = Self.libraryPlaylists()
        let preExistingIDs = Set(preExisting.map { $0.persistentID })
        var routeErrors: [String] = []
        if let cloudNote { routeErrors.append(cloudNote) }
        var emptyPlaylistLeft = false
        var createdIDs = preExistingIDs

        // Route 1: media library create + add by store id.
        let metadata = MPMediaPlaylistCreationMetadata(name: name)
        metadata.descriptionText = "由 HAo 歌单导入创建"
        do {
            let playlist: MPMediaPlaylist =
                try await withCheckedThrowingContinuation { continuation in
                    MPMediaLibrary.default().getPlaylist(
                        with: UUID(), creationMetadata: metadata
                    ) { playlist, error in
                        if let playlist {
                            continuation.resume(returning: playlist)
                        } else {
                            continuation.resume(throwing: error
                                ?? ImportError.message("建歌单失败，系统没给原因"))
                        }
                    }
                }
            createdIDs.insert(playlist.persistentID)
            let result = await addItems(to: playlist, resolved: resolved,
                                        total: items.count, progress: progress)
            if result.added > 0 {
                outcome.added = result.added
                for failure in result.failures {
                    recordFailure(index: failure.index, reason: failure.reason)
                }
                return finish()
            }
            emptyPlaylistLeft = true
            routeErrors.append("媒体库路线：歌单建好了但一首没加进去"
                + (result.failures.first.map { "（如《\(items[$0.index].source.title)》：\($0.reason)）" } ?? ""))
        } catch {
            routeErrors.append("媒体库路线建歌单失败：\(Self.describe(error))")
        }

        // Route 2: MusicKit creates the playlist, media
        // library adds by store id.
        var musicKitPlaylist: MusicKit.Playlist?
        do {
            musicKitPlaylist = try await MusicLibrary.shared.createPlaylist(name: name)
        } catch {
            routeErrors.append("MusicKit 路线建歌单失败：\(Self.categorize(error, stage: "建歌单"))")
        }
        if let musicKitPlaylist {
            var found: MPMediaPlaylist?
            for _ in 0..<6 where found == nil {
                found = Self.libraryPlaylists().first {
                    $0.name == name && !createdIDs.contains($0.persistentID)
                }
                if found == nil {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            if let found {
                createdIDs.insert(found.persistentID)
                let result = await addItems(to: found, resolved: resolved,
                                            total: items.count, progress: progress)
                if result.added > 0 {
                    outcome.added = result.added
                    for failure in result.failures {
                        recordFailure(index: failure.index, reason: failure.reason)
                    }
                    if emptyPlaylistLeft {
                        outcome.note = "另外留了一个同名空歌单，可以在 Apple Music 里删掉"
                    }
                    return finish()
                }
                emptyPlaylistLeft = true
                routeErrors.append("MusicKit 建的歌单按 id 加歌也失败"
                    + (result.failures.first.map { "（如《\(items[$0.index].source.title)》：\($0.reason)）" } ?? ""))
            } else {
                routeErrors.append("MusicKit 歌单建好了，但媒体库里暂时找不到它")
            }

            // Route 3: MusicKit per-song resolve + add.
            var added = 0
            var succeeded = Set<Int>()
            var failures: [(index: Int, reason: String)] = []
            var consecutiveSameFailure = 0
            var lastReason = ""
            for entry in resolved {
                let item = items[entry.index]
                let result = await resolveSong(source: item.source,
                                               matched: item.matched)
                var reason = result.error
                if let song = result.song {
                    reason = await addSong(song, to: musicKitPlaylist)
                }
                if let reason {
                    failures.append((entry.index, reason))
                    consecutiveSameFailure = reason == lastReason
                        ? consecutiveSameFailure + 1 : 1
                    lastReason = reason
                    if added == 0, consecutiveSameFailure >= 5 { break }
                } else {
                    added += 1
                    succeeded.insert(entry.index)
                    consecutiveSameFailure = 0
                    lastReason = ""
                }
                progress(min(items.count, added + failures.count), items.count)
            }
            if added > 0 {
                outcome.added = added
                for failure in failures {
                    recordFailure(index: failure.index, reason: failure.reason)
                }
                // Songs never attempted after the early stop.
                let attempted = Set(failures.map { $0.index }).union(succeeded)
                for entry in resolved where !attempted.contains(entry.index) {
                    recordFailure(index: entry.index,
                                  reason: "同类失败已停：\(lastReason)")
                }
                if emptyPlaylistLeft {
                    outcome.note = "另外留了一个同名空歌单，可以在 Apple Music 里删掉"
                }
                return finish()
            }
            routeErrors.append("MusicKit 逐首加入也失败"
                + (failures.first.map { "（如《\(items[$0.index].source.title)》：\($0.reason)）" } ?? ""))
        }

        // Route 4: existing same-name playlist, deduped.
        if let existing = preExisting.first(where: { $0.name == name }) {
            let result = await addItems(to: existing, resolved: resolved,
                                        total: items.count, progress: progress)
            if result.added > 0 {
                outcome.added = result.added
                for failure in result.failures {
                    recordFailure(index: failure.index, reason: failure.reason)
                }
                outcome.note = "新建歌单没成功，已加进已有的同名歌单「\(name)」（重复的歌没重复加）"
                return finish()
            }
            routeErrors.append("加进已有同名歌单也失败"
                + (result.failures.first.map { "（\($0.reason)）" } ?? ""))
        }

        throw ImportError.message(
            "建歌单没成功。\(routeErrors.joined(separator: "；"))"
            + (emptyPlaylistLeft ? "。已建好的空歌单留在 Apple Music 里" : ""))
    }
}
