import CryptoKit
import Foundation
import Security
import SwiftUI

/// Real Last.fm scrobbling with the user's own API key and
/// secret (from last.fm/api/account/create). Credentials and
/// the session key live in the Keychain, never in defaults
/// or logs. Flow: fill key/secret -> 连接 opens Last.fm
/// authorization in the browser -> back in the app tap
/// 完成连接 to exchange the token for a session key.
/// Plays are reported as now-playing immediately and
/// scrobbled once half the song (or 4 minutes) has played;
/// failures queue on device and retry on the next play.
@MainActor
final class LastFMService: ObservableObject {
    static let shared = LastFMService()

    @Published var username: String = UserDefaults.standard.string(forKey: "lastfmUser") ?? "" {
        didSet { UserDefaults.standard.set(username, forKey: "lastfmUser") }
    }
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "lastfmEnabled") {
        didSet { UserDefaults.standard.set(enabled, forKey: "lastfmEnabled") }
    }
    @Published var connected = false
    @Published var status = ""
    @Published var pendingCount = 0

    private var pendingToken = ""

    private init() {
        connected = Keychain.get("lastfmSession") != nil
        pendingCount = Self.loadPending().count
        if connected { status = "已连接，播放会自动记录" }
    }

    var apiKey: String {
        get { Keychain.get("lastfmKey") ?? "" }
        set { Keychain.set(newValue, for: "lastfmKey"); objectWillChange.send() }
    }
    var apiSecret: String {
        get { Keychain.get("lastfmSecret") ?? "" }
        set { Keychain.set(newValue, for: "lastfmSecret"); objectWillChange.send() }
    }
    private var sessionKey: String { Keychain.get("lastfmSession") ?? "" }

    var ready: Bool { enabled && connected && !apiKey.isEmpty }

    // MARK: - Auth

    /// Step 1: get a request token and return the Last.fm
    /// authorization page for the user to approve.
    func beginConnect() async -> URL? {
        status = ""
        guard !apiKey.isEmpty, !apiSecret.isEmpty else {
            status = "先填 API Key 和 Secret（在 last.fm/api/account/create 申请，免费）"
            return nil
        }
        do {
            let root = try await call(method: "auth.getToken",
                                      params: [:], signed: true, session: false)
            guard let token = root["token"] as? String, !token.isEmpty else {
                status = "Last.fm 没给授权令牌，检查 Key 是否正确"
                return nil
            }
            pendingToken = token
            return URL(string:
                "https://www.last.fm/api/auth/?api_key=\(apiKey)&token=\(token)")
        } catch {
            status = "连接失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// Step 2: after approving in the browser, exchange the
    /// token for a session key.
    func finishConnect() async {
        guard !pendingToken.isEmpty else {
            status = "先点连接，在浏览器里同意授权，再回来点完成连接"
            return
        }
        do {
            let root = try await call(method: "auth.getSession",
                                      params: ["token": pendingToken],
                                      signed: true, session: false)
            guard let session = root["session"] as? [String: Any],
                  let key = session["key"] as? String, !key.isEmpty else {
                status = "还没授权成功，在浏览器里点同意后再试"
                return
            }
            Keychain.set(key, for: "lastfmSession")
            if let name = session["name"] as? String, !name.isEmpty {
                username = name
            }
            connected = true
            enabled = true
            pendingToken = ""
            status = "已连接，播放会自动记录到 Last.fm"
        } catch {
            status = "完成连接失败：\(error.localizedDescription)"
        }
    }

    func disconnect() {
        Keychain.set("", for: "lastfmSession")
        connected = false
        status = "已断开"
    }

    // MARK: - Reporting

    func nowPlaying(title: String, artist: String, album: String,
                    duration: TimeInterval) {
        guard ready, !title.isEmpty else { return }
        Task {
            _ = try? await call(method: "track.updateNowPlaying",
                                params: trackParams(title, artist, album, duration),
                                signed: true, session: true)
        }
    }

    func scrobble(title: String, artist: String, album: String,
                  duration: TimeInterval, startedAt: Date) {
        guard ready, !title.isEmpty else { return }
        var params = trackParams(title, artist, album, duration)
        params["timestamp"] = String(Int(startedAt.timeIntervalSince1970))
        Task {
            do {
                _ = try await call(method: "track.scrobble",
                                   params: params, signed: true, session: true)
                await flushPending()
            } catch {
                var queue = Self.loadPending()
                queue.append(params)
                Self.savePending(Array(queue.suffix(50)))
                pendingCount = queue.count
            }
        }
    }

    private func flushPending() async {
        var queue = Self.loadPending()
        while let first = queue.first {
            do {
                _ = try await call(method: "track.scrobble",
                                   params: first, signed: true, session: true)
                queue.removeFirst()
            } catch { break }
        }
        Self.savePending(queue)
        pendingCount = queue.count
    }

    private func trackParams(_ title: String, _ artist: String,
                             _ album: String,
                             _ duration: TimeInterval) -> [String: String] {
        var params = ["track": title, "artist": artist]
        if !album.isEmpty { params["album"] = album }
        if duration > 0 { params["duration"] = String(Int(duration)) }
        return params
    }

    // MARK: - API

    private func call(method: String, params: [String: String],
                      signed: Bool, session: Bool) async throws -> [String: Any] {
        var all = params
        all["method"] = method
        all["api_key"] = apiKey
        if session { all["sk"] = sessionKey }
        if signed { all["api_sig"] = signature(all) }
        all["format"] = "json"

        var request = URLRequest(
            url: URL(string: "https://ws.audioscrobbler.com/2.0/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = all
            .map { "\(Self.formEncode($0.key))=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let root = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] else {
            throw ImportError.message("Last.fm 返回读不懂")
        }
        if let message = root["message"] as? String {
            throw ImportError.message(message)
        }
        return root
    }

    /// api_sig: md5 of sorted name+value pairs + secret.
    private func signature(_ params: [String: String]) -> String {
        let base = params.keys.sorted()
            .map { "\($0)\(params[$0] ?? "")" }
            .joined() + apiSecret
        let digest = Insecure.MD5.hash(data: Data(base.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - Offline queue

    private static var pendingURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir.appendingPathComponent("lastfm-pending.json")
    }

    private static func loadPending() -> [[String: String]] {
        guard let data = try? Data(contentsOf: pendingURL),
              let list = try? JSONDecoder().decode([[String: String]].self,
                                                   from: data)
        else { return [] }
        return list
    }

    private static func savePending(_ queue: [[String: String]]) {
        if let data = try? JSONEncoder().encode(queue) {
            try? data.write(to: pendingURL, options: .atomic)
        }
    }
}

/// Minimal Keychain string storage for the user's own
/// Last.fm credentials.
enum Keychain {
    static func set(_ value: String, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
