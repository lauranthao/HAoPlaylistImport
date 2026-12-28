import Foundation
import MediaPlayer
import SwiftUI
import UIKit
import WidgetKit

/// One playable song, from the user's library or from the
/// catalog (store id). Library songs keep their media
/// item so the system player can queue them directly.
struct LibrarySong: Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var storeID: String
    var coverURL: URL?
    var playCount: Int = 0
    var lastPlayed: Date?
    var rating: Int = 0
    var genre: String = ""
    var year: Int = 0

    static func == (lhs: LibrarySong, rhs: LibrarySong) -> Bool { lhs.id == rhs.id }
}

struct LibraryPlaylist: Identifiable {
    var id: UInt64
    var name: String
    var songs: [LibrarySong]
    var cover: UIImage?
}

struct LibraryAlbum: Identifiable {
    var id: String
    var title: String
    var artist: String
    var songs: [LibrarySong]
    var cover: UIImage?
}

struct LibraryArtist: Identifiable {
    var id: String
    var name: String
    var songs: [LibrarySong]
    var cover: UIImage?
}

/// Reads the user's Apple Music library through the system
/// media library: playlists, albums, artists, songs,
/// recently played and most played. Needs the same media
/// authorization the importer already asks for.
@MainActor
final class LibraryStore: ObservableObject {
    @Published var playlists: [LibraryPlaylist] = []
    @Published var albums: [LibraryAlbum] = []
    @Published var artists: [LibraryArtist] = []
    @Published var songs: [LibrarySong] = []
    @Published var loaded = false
    @Published var note = ""

    private var artworkCache: [String: UIImage] = [:]
    private var itemsByPersistentID: [UInt64: MPMediaItem] = [:]

    /// Cached media items for library songs, in list order.
    /// Playback must not build a contains-predicate over
    /// persistent IDs: MediaPlayer rejects that predicate
    /// shape at runtime and the tap crashes the app.
    func mediaItems(for songs: [LibrarySong]) -> [MPMediaItem] {
        if itemsByPersistentID.isEmpty {
            let all = MPMediaQuery.songs().items ?? []
            itemsByPersistentID = Dictionary(
                all.map { ($0.persistentID, $0) },
                uniquingKeysWith: { first, _ in first })
        }
        var seen = Set<UInt64>()
        return songs.compactMap { song in
            guard let id = UInt64(song.id), seen.insert(id).inserted
            else { return nil }
            return itemsByPersistentID[id]
        }
    }

    func artwork(for song: LibrarySong) -> UIImage? { artworkCache[song.id] }

    func load() async {
        let auth = await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard auth == .authorized else {
            note = "媒体库没授权，到系统设置里打开媒体与 Apple Music 权限"
            loaded = true
            return
        }
        let allItems = MPMediaQuery.songs().items ?? []
        itemsByPersistentID = Dictionary(
            allItems.map { ($0.persistentID, $0) },
            uniquingKeysWith: { first, _ in first })
        var byID: [String: LibrarySong] = [:]
        for item in allItems {
            let song = Self.song(from: item)
            byID[song.id] = song
            if artworkCache[song.id] == nil,
               let image = item.artwork?.image(at: CGSize(width: 300, height: 300)) {
                artworkCache[song.id] = image
            }
        }
        songs = Array(byID.values).sorted { $0.title < $1.title }

        playlists = (MPMediaQuery.playlists().collections ?? []).compactMap { collection in
            guard let playlist = collection as? MPMediaPlaylist else { return nil }
            let items = playlist.items
            let list = items.map { Self.song(from: $0) }
            let cover = items.first.flatMap {
                $0.artwork?.image(at: CGSize(width: 400, height: 400))
            }
            return LibraryPlaylist(
                id: playlist.persistentID,
                name: playlist.name ?? "未命名歌单",
                songs: list, cover: cover)
        }

        albums = (MPMediaQuery.albums().collections ?? []).compactMap { collection in
            guard let first = collection.items.first else { return nil }
            return LibraryAlbum(
                id: String(first.albumPersistentID),
                title: first.albumTitle ?? "未知专辑",
                artist: first.albumArtist ?? first.artist ?? "",
                songs: collection.items.map { Self.song(from: $0) },
                cover: first.artwork?.image(at: CGSize(width: 400, height: 400)))
        }.sorted { $0.title < $1.title }

        artists = (MPMediaQuery.artists().collections ?? []).compactMap { collection in
            guard let first = collection.items.first else { return nil }
            return LibraryArtist(
                id: String(first.artistPersistentID),
                name: first.artist ?? "未知艺人",
                songs: collection.items.map { Self.song(from: $0) },
                cover: first.artwork?.image(at: CGSize(width: 400, height: 400)))
        }.sorted { $0.name < $1.name }

        loaded = true
        syncWidget()
    }

    func syncWidget(current: LibrarySong? = nil, isPlaying: Bool? = nil) {
        var snapshot = WidgetShared.load()
        snapshot.songCount = songs.count
        snapshot.albumCount = albums.count
        snapshot.artistCount = artists.count
        snapshot.playlistCount = playlists.count
        snapshot.recentTitles = recentlyPlayed.prefix(5).map(\.title)
        if let current {
            snapshot.title = current.title
            snapshot.artist = current.artist
            snapshot.album = current.album
        }
        if let isPlaying { snapshot.isPlaying = isPlaying }
        WidgetShared.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func song(from item: MPMediaItem) -> LibrarySong {
        LibrarySong(
            id: String(item.persistentID),
            title: item.title ?? "未知歌曲",
            artist: item.artist ?? "",
            album: item.albumTitle ?? "",
            duration: item.playbackDuration,
            storeID: item.playbackStoreID,
            coverURL: nil,
            playCount: item.playCount,
            lastPlayed: item.lastPlayedDate,
            rating: item.rating,
            genre: item.genre ?? "",
            year: item.releaseDate.map {
                Calendar.current.component(.year, from: $0)
            } ?? 0)
    }

    var recentlyPlayed: [LibrarySong] {
        songs.filter { $0.lastPlayed != nil }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
    }

    var favorites: [LibrarySong] {
        let starred = PlayerEngine.starredIDs
        let rated = songs.filter { $0.rating >= 4 || starred.contains($0.id) }
        let pool = rated.isEmpty ? songs.filter { $0.playCount > 0 } : rated
        return pool.sorted { $0.playCount > $1.playCount }
    }

    /// Merge several library playlists into one new playlist
    /// through the system media library, de-duplicated by
    /// store id. Songs without a store id cannot be added
    /// this way and are counted honestly.
    func mergePlaylists(_ selected: [LibraryPlaylist],
                        name: String) async throws -> (added: Int, skipped: Int) {
        var seen = Set<String>()
        var ids: [String] = []
        var skipped = 0
        for playlist in selected {
            for song in playlist.songs {
                if song.storeID.isEmpty || song.storeID == "0" {
                    skipped += 1
                } else if seen.insert(song.storeID).inserted {
                    ids.append(song.storeID)
                } else {
                    skipped += 1
                }
            }
        }
        guard !ids.isEmpty else {
            throw ImportError.message("选中的歌单里没有可合并的歌（缺曲库 id）")
        }
        let cloudNote = await AppleMusicService.cloudLibraryNote()
        let metadata = MPMediaPlaylistCreationMetadata(name: name)
        let playlist: MPMediaPlaylist = try await withCheckedThrowingContinuation { continuation in
            MPMediaLibrary.default().getPlaylist(
                with: UUID(), creationMetadata: metadata
            ) { playlist, error in
                if let playlist {
                    continuation.resume(returning: playlist)
                } else if let error {
                    continuation.resume(throwing: ImportError.message(
                        "合并建歌单失败：\(AppleMusicService.describe(error))"
                        + (cloudNote.map { "；\($0)" } ?? "")))
                } else {
                    continuation.resume(throwing: ImportError.message(
                        "合并建歌单失败，系统没给原因"
                        + (cloudNote.map { "；\($0)" } ?? "")))
                }
            }
        }
        var added = 0
        var firstFailure = ""
        for id in ids {
            let failure: String? = await withCheckedContinuation { continuation in
                playlist.addItem(withProductID: id) { error in
                    continuation.resume(returning: error.map {
                        AppleMusicService.describe($0)
                    })
                }
            }
            if let failure {
                skipped += 1
                if firstFailure.isEmpty { firstFailure = failure }
            } else {
                added += 1
            }
        }
        guard added > 0 else {
            throw ImportError.message(
                "合并歌单建好了但一首没加进去：\(firstFailure)"
                + (cloudNote.map { "；\($0)" } ?? ""))
        }
        await load()
        return (added, skipped)
    }
}

/// Playback through the system music player: library songs
/// queue as media items, catalog songs by store id. The
/// mini bar and the full player both read this.
@MainActor
final class PlayerEngine: ObservableObject {
    @Published var current: LibrarySong?
    @Published var queue: [LibrarySong] = []
    @Published var index = 0
    @Published var isPlaying = false
    @Published var position: TimeInterval = 0
    @Published var error = ""
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffle = false
    @Published var starredVersion = 0

    enum RepeatMode: String, CaseIterable {
        case off = "关闭", all = "循环全部", one = "单曲循环"
    }

    static var starredIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "starredSongs") ?? [])
    }

    func isStarred(_ song: LibrarySong) -> Bool {
        _ = starredVersion
        return song.rating >= 4 || Self.starredIDs.contains(song.id)
    }

    func toggleStar(_ song: LibrarySong) {
        var ids = Self.starredIDs
        if ids.contains(song.id) { ids.remove(song.id) }
        else { ids.insert(song.id) }
        UserDefaults.standard.set(Array(ids), forKey: "starredSongs")
        starredVersion += 1
    }

    private var playStartedAt = Date()
    private var scrobbledCurrent = false
    weak var store: LibraryStore?

    private let player = MPMusicPlayerController.applicationQueuePlayer
    private var timer: Timer?
    private var anchorPosition: TimeInterval = 0
    private var isStarting = false
    private var anchorDate = Date()

    init() {
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerPlaybackStateDidChange,
            object: player, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncState() }
        }
        NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerNowPlayingItemDidChange,
            object: player, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncItem() }
        }
    }

    private func syncState() {
        isPlaying = player.playbackState == .playing
        anchorPosition = player.currentPlaybackTime
        anchorDate = Date()
        position = anchorPosition
        store?.syncWidget(current: current, isPlaying: isPlaying)
    }

    private func syncItem() {
        guard let item = player.nowPlayingItem else { return }
        let id = String(item.persistentID)
        if let found = queue.firstIndex(where: {
            $0.id == id || (!$0.storeID.isEmpty && $0.storeID != "0"
                && $0.storeID == item.playbackStoreID)
        }) {
            index = found
            current = queue[found]
        }
        syncState()
    }

    func play(_ song: LibrarySong, in list: [LibrarySong]) {
        error = ""
        if UserDefaults.standard.string(forKey: "playMode") == "Apple Music",
           !song.storeID.isEmpty, song.storeID != "0",
           let url = URL(string:
               "https://music.apple.com/\(AppleMusicService.preferredStorefront.lowercased())/song/\(song.storeID)") {
            queue = list.isEmpty ? [song] : list
            index = queue.firstIndex(of: song) ?? 0
            current = song
            UIApplication.shared.open(url)
            return
        }
        queue = list.isEmpty ? [song] : list
        index = queue.firstIndex(of: song) ?? 0
        current = song
        isStarting = true
        position = 0
        // Library songs queue from the cached media items so
        // next/previous follow the list. Never query with a
        // contains-predicate over persistent IDs: MediaPlayer
        // throws on that predicate shape and tapping a song
        // crashed the app. Catalog-only songs queue by store
        // id, starting at the tapped song.
        if let items = store?.mediaItems(for: queue),
           let tapped = items.first(where: {
               String($0.persistentID) == song.id
           }) {
            player.setQueue(with: MPMediaItemCollection(items: items))
            player.nowPlayingItem = tapped
            start()
            return
        }
        var seenStoreIDs = Set<String>()
        let storeIDs = queue.map { $0.storeID }.filter {
            !$0.isEmpty && $0 != "0" && seenStoreIDs.insert($0).inserted
        }
        guard storeIDs.contains(song.storeID) else {
            isStarting = false
            error = "这首歌没有可播放的曲库 id"
            return
        }
        let descriptor = MPMusicPlayerStoreQueueDescriptor(storeIDs: storeIDs)
        descriptor.startItemID = song.storeID
        player.setQueue(with: descriptor)
        start()
    }

    private func start() {
        player.prepareToPlay { [weak self] prepareError in
            Task { @MainActor in
                guard let self else { return }
                self.isStarting = false
                if let prepareError {
                    self.error = "播放失败：\(prepareError.localizedDescription)"
                    return
                }
                self.player.play()
                self.isPlaying = true
                self.playStartedAt = Date()
                self.scrobbledCurrent = false
                if let song = self.current {
                    LastFMService.shared.nowPlaying(
                        title: song.title, artist: song.artist,
                        album: song.album, duration: song.duration)
                    if let image = self.store?.artwork(for: song) {
                        WidgetShared.saveCover(
                            image.jpegData(compressionQuality: 0.8))
                    } else if let url = song.coverURL {
                        Task {
                            if let data = try? await Net.data(url) {
                                WidgetShared.saveCover(data)
                                WidgetCenter.shared.reloadAllTimelines()
                            }
                        }
                    }
                }
                self.store?.syncWidget(current: self.current,
                                       isPlaying: true)
                self.anchorPosition = 0
                self.anchorDate = Date()
                self.position = 0
                self.startTimer()
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlaying, !self.isStarting {
                    // System readback can freeze at 0; advance
                    // from the anchor and re-anchor when the
                    // readback is believable.
                    let computed = self.anchorPosition
                        + Date().timeIntervalSince(self.anchorDate)
                    let readback = self.player.currentPlaybackTime
                    if readback > 0.5, abs(readback - computed) > 2 {
                        self.anchorPosition = readback
                        self.anchorDate = Date()
                        self.position = readback
                    } else {
                        self.position = computed
                    }
                    if let current = self.current, current.duration > 30,
                       !self.scrobbledCurrent,
                       self.position >= min(current.duration / 2, 240) {
                        self.scrobbledCurrent = true
                        LastFMService.shared.scrobble(
                            title: current.title, artist: current.artist,
                            album: current.album,
                            duration: current.duration,
                            startedAt: self.playStartedAt)
                    }
                    if let current = self.current, current.duration > 0,
                       self.position >= current.duration - 0.3 {
                        self.next()
                    }
                }
            }
        }
    }

    func toggle() {
        if isPlaying {
            player.pause()
            isPlaying = false
            store?.syncWidget(current: current, isPlaying: false)
            anchorPosition = position
            anchorDate = Date()
        } else {
            player.play()
            isPlaying = true
            store?.syncWidget(current: current, isPlaying: true)
            anchorDate = Date()
            startTimer()
        }
    }

    func next() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one, let current {
            play(current, in: queue)
            return
        }
        if shuffle, queue.count > 1 {
            var pick = index
            while pick == index { pick = Int.random(in: queue.indices) }
            play(queue[pick], in: queue)
            return
        }
        let nextIndex = index + 1
        if nextIndex < queue.count {
            play(queue[nextIndex], in: queue)
        } else if repeatMode == .all {
            play(queue[0], in: queue)
        } else {
            player.stop()
            isPlaying = false
            position = 0
            store?.syncWidget(current: current, isPlaying: false)
        }
    }

    func cycleRepeat() {
        repeatMode = repeatMode == .off ? .all
            : repeatMode == .all ? .one : .off
    }

    func previous() {
        if position > 3 {
            seek(0)
            return
        }
        guard index > 0 else { seek(0); return }
        play(queue[index - 1], in: queue)
    }

    func seek(_ time: TimeInterval) {
        player.currentPlaybackTime = time
        anchorPosition = time
        anchorDate = Date()
        position = time
    }
}

/// Lyrics from LRCLIB (public, no key): synced LRC when it
/// exists, plain text otherwise. Word highlighting splits
/// the current line across its time span; it is an
/// estimate and the UI says so when there is no synced
/// data at all.
struct LyricLine: Identifiable {
    var id: Int
    var time: TimeInterval
    var text: String
}

enum LyricsFetcher {
    static func fetch(title: String, artist: String,
                      duration: TimeInterval) async -> [LyricLine] {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(Int(duration))),
        ]
        guard let url = components.url,
              let data = try? await Net.data(url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [] }
        if let synced = root["syncedLyrics"] as? String, !synced.isEmpty {
            return parse(synced)
        }
        if let plain = root["plainLyrics"] as? String, !plain.isEmpty {
            return plain.split(separator: "\n").enumerated().map {
                LyricLine(id: $0.offset, time: -1, text: String($0.element))
            }
        }
        return []
    }

    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for raw in lrc.split(separator: "\n") {
            let text = String(raw)
            guard let close = text.firstIndex(of: "]"),
                  text.hasPrefix("[") else { continue }
            let stamp = text[text.index(after: text.startIndex)..<close]
            let parts = stamp.split(separator: ":")
            guard parts.count == 2,
                  let minutes = Double(parts[0]),
                  let seconds = Double(parts[1]) else { continue }
            let body = text[text.index(after: close)...]
                .trimmingCharacters(in: .whitespaces)
            if !body.isEmpty {
                lines.append(LyricLine(id: lines.count,
                                       time: minutes * 60 + seconds,
                                       text: body))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
