import Foundation

/// Playlist link parsing, adapted from Soda's import chain:
/// share text carries a short link, follow the redirect, then
/// read the public playlist detail for that platform. Migu's
/// public endpoints need a login session, so it says so
/// plainly instead of pretending to parse.
enum PlaylistParser {
    static func parse(_ text: String) async throws -> SourcePlaylist {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rawLink = Net.firstMatch(trimmed, pattern: #"(https?://[^\s]+)"#) {
            let link = rawLink.trimmingCharacters(
                in: CharacterSet(charactersIn: "，。；：、）】》」』”’.,;:!?)]}>"))
            let shortLinks = ["163cn.tv", "c6.y.qq.com", "t.cn", "url.cn", "v.douyin.com", "spotify.link", "spotify.app.link"]
            if shortLinks.contains(where: { link.contains($0) }) {
                let resolved = await resolveRedirect(link)
                if resolved != link { trimmed = resolved }
            }
        }
        if trimmed.contains("spotify.com") || trimmed.contains("spotify:playlist:") {
            guard let id = Net.firstMatch(trimmed, pattern: #"playlist[/:]([A-Za-z0-9]+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await spotify(id)
        }
        if trimmed.contains("music.163.com") || trimmed.contains("163cn.tv") {
            guard let id = Net.firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await netease(id)
        }
        if trimmed.contains("y.qq.com") || trimmed.contains("qq.com") {
            guard let id = Net.firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"disstid=(\d+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await qq(id)
        }
        if trimmed.contains("kugou.com") {
            guard let id = Net.firstMatch(trimmed, pattern: #"special/single/(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"plist/list/(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"specialid=(\d+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await kugou(id)
        }
        if trimmed.contains("kuwo.cn") || trimmed.contains("bodian") {
            guard let id = Net.firstMatch(trimmed, pattern: #"(?<![A-Za-z])pid=(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"playlist_detail/(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
                    ?? Net.firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await kuwo(id, bodian: trimmed.contains("bodian"))
        }
        if trimmed.contains("douyin.com/qishui") || trimmed.contains("qishui") {
            guard let id = Net.firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
            else { throw ImportError.message("链接里没找到歌单，换个链接试试") }
            return try await qishui(id)
        }
        if trimmed.contains("migu.cn") {
            throw ImportError.message("咪咕歌单暂时读不到：公开接口要登录才能读，换个链接或粘贴歌曲文本（每行「歌名 - 歌手」）")
        }
        if trimmed.contains("http://") || trimmed.contains("https://") {
            throw ImportError.message("这个链接暂时认不出来，支持 Spotify、网易云、QQ、酷狗、酷我、波点、汽水的歌单链接")
        }
        return try textLines(trimmed)
    }

    /// Plain text fallback: one "歌名 - 歌手" per line, an
    /// optional trailing length ("3:45") is kept for matching.
    static func textLines(_ text: String) throws -> SourcePlaylist {
        let lines = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw ImportError.message("先粘贴歌单链接或歌曲文本") }
        var songs: [SourceSong] = []
        for raw in lines.prefix(500) {
            var line = raw.replacingOccurrences(
                of: #"^\s*(?:\[\d+\]|\(\d+\)|\d+\s*[.、)）:：])\s*"#,
                with: "", options: .regularExpression)
            var durationMS = 0
            if let match = Net.firstMatch(line, pattern: #"(\d{1,3}):([0-5]\d)\s*$"#),
               let seconds = Net.firstMatch(line, pattern: #"\d{1,3}:([0-5]\d)\s*$"#) {
                durationMS = ((Int(match) ?? 0) * 60 + (Int(seconds) ?? 0)) * 1000
                line = line.replacingOccurrences(
                    of: #"[\s\-–—|]*[\(\[（【]?\d{1,3}:[0-5]\d[\)\]）】]?\s*$"#,
                    with: "", options: .regularExpression)
            }
            var title = line, artist = ""
            for separator in [" - ", " – ", " — ", " | ", "\t"] {
                if let range = line.range(of: separator) {
                    title = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                    artist = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            guard !title.isEmpty else { continue }
            songs.append(SourceSong(title: title, artist: artist, durationMS: durationMS))
        }
        guard !songs.isEmpty else { throw ImportError.message("没有读到歌曲，检查一下文本再试") }
        return SourcePlaylist(name: "导入歌单", platform: .text, songs: songs,
                              dropped: max(lines.count - songs.count, 0))
    }

    private static func resolveRedirect(_ link: String) async -> String {
        guard let url = URL(string: link) else { return link }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await Net.session.data(for: request),
              let final = response.url?.absoluteString, !final.isEmpty else { return link }
        return final
    }

    /// Spotify public playlist via the embed page, which
    /// server-renders the track list as JSON (no account or
    /// API key needed). Private playlists return no tracks
    /// and say so plainly.
    static func spotify(_ id: String) async throws -> SourcePlaylist {
        let html = try await Net.text(
            URL(string: "https://open.spotify.com/embed/playlist/\(id)")!)
        guard let jsonText = Net.firstMatch(
                html, pattern: #"<script id="__NEXT_DATA__"[^>]*>([\s\S]*?)</script>"#),
              let data = jsonText.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw ImportError.message("歌单为空或无法读取（Spotify 歌单要公开）") }
        var entity: [String: Any] = [:]
        var tracks: [[String: Any]] = []
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let list = dict["trackList"] as? [Any], !list.isEmpty, tracks.isEmpty {
                    tracks = list.compactMap { $0 as? [String: Any] }
                    entity = dict
                }
                for child in dict.values { walk(child) }
            } else if let list = value as? [Any] {
                for child in list { walk(child) }
            }
        }
        walk(root)
        let songs = tracks.compactMap { item -> SourceSong? in
            let title = Net.str(item["title"]).isEmpty
                ? Net.str(item["name"]) : Net.str(item["title"])
            guard !title.isEmpty else { return nil }
            var artist = Net.str(item["subtitle"])
            if artist.isEmpty {
                artist = Net.list(item["artists"])
                    .map { Net.str($0["name"]) }.joined(separator: " / ")
            }
            let album = Net.dict(item["album"])
            return SourceSong(
                title: title, artist: artist,
                album: Net.str(album["name"]),
                durationMS: Net.int(item["duration"] ?? item["duration_ms"]))
        }
        guard !songs.isEmpty else {
            throw ImportError.message("歌单为空或无法读取（Spotify 歌单要公开）")
        }
        var name = Net.str(entity["name"])
        if name.isEmpty { name = Net.str(entity["title"]) }
        return SourcePlaylist(name: name.isEmpty ? "导入歌单" : name,
                              platform: .spotify, songs: songs)
    }

    private static func neteaseSong(_ item: [String: Any]) -> SourceSong {
        let artists = Net.list(item["artists"] ?? item["ar"])
            .map { Net.str($0["name"]) }.joined(separator: " / ")
        let album = Net.dict(item["album"] ?? item["al"])
        return SourceSong(title: Net.str(item["name"]), artist: artists,
                          album: Net.str(album["name"]),
                          durationMS: Net.int(item["duration"] ?? item["dt"]),
                          cover: Net.str(album["picUrl"]).isEmpty ? nil : Net.str(album["picUrl"]))
    }

    static func netease(_ id: String) async throws -> SourcePlaylist {
        let headers = ["Referer": "https://music.163.com/"]
        let url = Net.url("https://music.163.com/api/v6/playlist/detail", [("id", id)])
        let json = try await Net.json(url, headers: headers)
        let playlist = Net.dict(json["playlist"])
        let ids = Net.list(playlist["trackIds"]).map { Net.str($0["id"]) }.filter { !$0.isEmpty }
        var byID: [String: SourceSong] = [:]
        for chunkStart in stride(from: 0, to: ids.count, by: 200) {
            let chunk = Array(ids[chunkStart..<min(chunkStart + 200, ids.count)])
            let detailURL = Net.url("https://music.163.com/api/song/detail",
                                    [("ids", "[" + chunk.joined(separator: ",") + "]")])
            guard let detail = try? await Net.json(detailURL, headers: headers) else { continue }
            for item in Net.list(detail["songs"]) {
                byID[Net.str(item["id"])] = neteaseSong(item)
            }
        }
        var songs = ids.compactMap { byID[$0] }.filter { !$0.title.isEmpty }
        if songs.isEmpty {
            songs = Net.list(playlist["tracks"]).map(neteaseSong).filter { !$0.title.isEmpty }
        }
        guard !songs.isEmpty else { throw ImportError.message("歌单为空或无法读取") }
        let name = Net.str(playlist["name"])
        return SourcePlaylist(name: name.isEmpty ? "导入歌单" : name, platform: .netease,
                              songs: songs,
                              dropped: ids.isEmpty ? 0 : max(ids.count - songs.count, 0))
    }

    static func qq(_ id: String) async throws -> SourcePlaylist {
        var songs: [SourceSong] = []
        var rawCount = 0
        var name = ""
        var begin = 0
        while begin < 2000 {
            let body: [String: Any] = [
                "comm": ["ct": 24, "cv": 0],
                "cdinfo": ["module": "music.srfDissInfo.DissInfo",
                           "method": "CgiGetDiss",
                           "param": ["disstid": Int(id) ?? 0, "enc_host_uin": "",
                                     "tag": 1, "userinfo": 1,
                                     "song_begin": begin, "song_num": 100]],
            ]
            var request = URLRequest(url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!,
                                     timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, _) = try await Net.session.data(for: request)
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { throw ImportError.message("歌单为空或无法读取") }
            let cd = Net.dict(Net.dict(root["cdinfo"])["data"])
            if name.isEmpty { name = Net.str(Net.dict(cd["dirinfo"])["title"]) }
            let list = Net.list(cd["songlist"])
            if list.isEmpty { break }
            rawCount += list.count
            songs += list.map { item in
                let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }
                    .joined(separator: " / ")
                let album = Net.dict(item["album"] ?? item["al"])
                let albumMid = Net.str(album["mid"])
                return SourceSong(
                    title: Net.str(item["title"]).isEmpty ? Net.str(item["name"]) : Net.str(item["title"]),
                    artist: artists, album: Net.str(album["name"]),
                    durationMS: Net.int(item["interval"]) * 1000,
                    cover: albumMid.isEmpty ? nil
                        : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(albumMid).jpg")
            }.filter { !$0.title.isEmpty }
            begin += list.count
            if Net.int(cd["hasmore"]) == 0 { break }
        }
        guard !songs.isEmpty else { throw ImportError.message("歌单为空或无法读取") }
        return SourcePlaylist(name: name.isEmpty ? "导入歌单" : name, platform: .qq,
                              songs: songs, dropped: max(rawCount - songs.count, 0))
    }

    static func kugou(_ id: String) async throws -> SourcePlaylist {
        let html = try await Net.text(URL(string: "https://www.kugou.com/yy/special/single/\(id).html")!)
        guard let start = html.range(of: "data=[") else {
            throw ImportError.message("歌单为空或无法读取")
        }
        var depth = 0
        var end: String.Index?
        var idx = html.index(before: start.upperBound)
        while idx < html.endIndex {
            let ch = html[idx]
            if ch == "[" { depth += 1 }
            if ch == "]" { depth -= 1; if depth == 0 { end = idx; break } }
            idx = html.index(after: idx)
        }
        guard let end,
              let data = String(html[html.index(before: start.upperBound)...end]).data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { throw ImportError.message("歌单为空或无法读取") }
        let songs = list.map { item -> SourceSong in
            var cover = Net.str(Net.dict(item["trans_param"])["union_cover"])
            cover = cover.replacingOccurrences(of: "{size}", with: "400")
            let artist = Net.str(item["author_name"]).isEmpty
                ? Net.str(item["singername"]) : Net.str(item["author_name"])
            return SourceSong(title: Net.str(item["songname"]), artist: artist,
                              album: Net.str(item["album_name"]),
                              durationMS: Net.int(item["timelength"]),
                              cover: cover.isEmpty ? nil : cover)
        }.filter { !$0.title.isEmpty }
        guard !songs.isEmpty else { throw ImportError.message("歌单为空或无法读取") }
        var name = Net.firstMatch(html, pattern: #"<title>(.*?)_精选集"#) ?? ""
        if name.isEmpty { name = Net.firstMatch(html, pattern: #"<title>(.*?)</title>"#) ?? "" }
        return SourcePlaylist(name: name.isEmpty ? "导入歌单" : name, platform: .kugou,
                              songs: songs, dropped: max(list.count - songs.count, 0))
    }

    /// KuWo playlist detail; Bodian shares the same catalog ids.
    static func kuwo(_ id: String, bodian: Bool) async throws -> SourcePlaylist {
        var songs: [SourceSong] = []
        var name = ""
        var total = Int.max
        var page = 1
        while songs.count < total && page <= 20 {
            let url = Net.url("https://wapi.kuwo.cn/api/www/playlist/playListInfo",
                              [("pid", id), ("pn", "\(page)"), ("rn", "100")])
            let json = try await Net.json(url, headers: ["Referer": "https://www.kuwo.cn/"])
            let data = Net.dict(json["data"])
            if name.isEmpty { name = Net.str(data["name"]) }
            total = Net.int(data["total"])
            let list = Net.list(data["musicList"])
            if list.isEmpty { break }
            songs += list.map { item in
                SourceSong(title: Net.str(item["name"]), artist: Net.str(item["artist"]),
                           album: Net.str(item["album"]),
                           durationMS: Net.int(item["duration"]) * 1000,
                           cover: Net.str(item["pic"]).isEmpty ? nil : Net.str(item["pic"]))
            }.filter { !$0.title.isEmpty }
            page += 1
        }
        guard !songs.isEmpty else { throw ImportError.message("歌单为空或无法读取") }
        return SourcePlaylist(name: name.isEmpty ? "导入歌单" : name,
                              platform: bodian ? .bodian : .kuwo, songs: songs,
                              dropped: total == Int.max ? 0 : max(total - songs.count, 0))
    }

    /// Qishui playlist page is server-rendered with a track table.
    static func qishui(_ id: String) async throws -> SourcePlaylist {
        let html = try await Net.text(URL(string: "https://www.douyin.com/qishui/playlist/\(id)")!)
        let pattern = #"track-name">([^<]+)(?:<!-- -->)?\s*(?:<span[^>]*>[^<]*</span>)?</td><td class="artist-name">([^<]*)</td><td class="album-name">([^<]*)</td><td>(\d+):(\d+)</td>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            throw ImportError.message("歌单为空或无法读取")
        }
        var songs: [SourceSong] = []
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for match in matches {
            func group(_ i: Int) -> String {
                guard let range = Range(match.range(at: i), in: html) else { return "" }
                return String(html[range]).trimmingCharacters(in: .whitespaces)
            }
            let title = group(1)
            guard !title.isEmpty else { continue }
            let duration = (Int(group(4)) ?? 0) * 60 + (Int(group(5)) ?? 0)
            songs.append(SourceSong(title: title, artist: group(2), album: group(3),
                                    durationMS: duration * 1000))
        }
        guard !songs.isEmpty else { throw ImportError.message("歌单为空或无法读取") }
        var name = Net.firstMatch(html, pattern: #"<title[^>]*>(.*?)\s*-\s*汽水音乐</title>"#) ?? ""
        if name.isEmpty { name = "导入歌单" }
        return SourcePlaylist(name: name, platform: .qishui, songs: songs,
                              dropped: max(matches.count - songs.count, 0))
    }
}
