import Foundation

enum SourcePlatform: String, Codable {
    case spotify = "Spotify"
    case netease = "网易云音乐"
    case qq = "QQ音乐"
    case kugou = "酷狗音乐"
    case kuwo = "酷我音乐"
    case bodian = "波点音乐"
    case qishui = "汽水音乐"
    case text = "文本"
}

struct SourceSong: Identifiable, Equatable, Codable {
    var id = UUID()
    var title: String
    var artist: String
    var album: String = ""
    var durationMS: Int = 0
    var cover: String?
}

struct SourcePlaylist {
    var name: String
    var platform: SourcePlatform
    var songs: [SourceSong]
    var dropped: Int = 0
}

enum ImportError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

enum Net {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static func url(_ base: String, _ query: [(String, String)] = []) -> URL {
        var components = URLComponents(string: base)!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return components.url!
    }

    static func data(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (data, _) = try await session.data(for: request)
        return data
    }

    static func json(_ url: URL, headers: [String: String] = [:]) async throws -> [String: Any] {
        let data = try await data(url, headers: headers)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ImportError.message("歌单为空或无法读取")
        }
        return root
    }

    static func text(_ url: URL, headers: [String: String] = [:]) async throws -> String {
        String(decoding: try await data(url, headers: headers), as: UTF8.self)
    }

    static func dict(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    static func list(_ value: Any?) -> [[String: Any]] {
        (value as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }
    static func str(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
    static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) ?? 0 }
        return 0
    }

    static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
