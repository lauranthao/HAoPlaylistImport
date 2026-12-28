import SwiftUI
import UIKit

// MARK: - Shared bits

func timeText(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return "\(total / 60):\(String(format: "%02d", total % 60))"
}

struct SongCover: View {
    var song: LibrarySong
    var store: LibraryStore
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let image = store.artwork(for: song) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url = song.coverURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else { placeholder }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
    }

    private var placeholder: some View {
        ZStack {
            Color.pink.opacity(0.14)
            Image(systemName: "music.note").foregroundStyle(.pink)
        }
    }
}

struct SongRow: View {
    var song: LibrarySong
    var store: LibraryStore
    var player: PlayerEngine
    var list: [LibrarySong]

    var body: some View {
        Button { player.play(song, in: list) } label: {
            HStack(spacing: 10) {
                SongCover(song: song, store: store)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.subheadline.bold())
                        .foregroundStyle(player.current == song ? AnyShapeStyle(.pink) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Text("\(song.artist)\(song.album.isEmpty ? "" : " · \(song.album)")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if player.current == song {
                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                        .foregroundStyle(.pink)
                }
                Text(timeText(song.duration)).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct CircleIconButton: View {
    var symbol: String
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(Color.secondary.opacity(0.16), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 资料库

struct LibraryTab: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var segment = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        CircleIconButton(symbol: "line.3.horizontal")
                        Spacer()
                        Picker("", selection: $segment) {
                            Text("歌单").tag(0)
                            Text("专辑").tag(1)
                            Text("艺人").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                        Spacer()
                        CircleIconButton(symbol: "music.note") {
                            if let first = store.songs.first {
                                player.play(first, in: store.songs)
                            }
                        }
                    }
                    .padding(.horizontal)
                    if !store.note.isEmpty {
                        Text(store.note).font(.caption).foregroundStyle(.orange)
                            .padding(.horizontal)
                    }
                    if segment == 0 { playlistGrid }
                    else if segment == 1 { albumGrid }
                    else { artistGrid }
                }
                .padding(.top, 8)
                .padding(.bottom, 150)
            }
            .navigationBarHidden(true)
            .task { if !store.loaded { await store.load() } }
            .refreshable { await store.load() }
        }
    }

    private var playlistGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                  spacing: 14) {
            ForEach(store.playlists) { playlist in
                NavigationLink {
                    SongListPage(title: playlist.name, songs: playlist.songs,
                                 store: store, player: player)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        coverImage(playlist.cover, star: playlist.name.contains("喜爱"))
                        Text(playlist.name).font(.subheadline.bold())
                            .foregroundStyle(.primary).lineLimit(1)
                        Text("\(playlist.songs.count) 首")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            if store.loaded, store.playlists.isEmpty {
                Text("资料库里还没有歌单，先去宝藏库迁移一个。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
    }

    private var albumGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                  spacing: 14) {
            ForEach(store.albums) { album in
                NavigationLink {
                    SongListPage(title: album.title, songs: album.songs,
                                 store: store, player: player)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        coverImage(album.cover, star: false)
                        Text(album.title).font(.subheadline.bold())
                            .foregroundStyle(.primary).lineLimit(1)
                        Text(album.artist).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    private var artistGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                  spacing: 14) {
            ForEach(store.artists) { artist in
                NavigationLink {
                    SongListPage(title: artist.name, songs: artist.songs,
                                 store: store, player: player)
                } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let cover = artist.cover {
                                Image(uiImage: cover).resizable().scaledToFill()
                            } else {
                                ZStack {
                                    Color.pink.opacity(0.14)
                                    Image(systemName: "person.fill")
                                        .font(.largeTitle).foregroundStyle(.pink)
                                }
                            }
                        }
                        .frame(width: 120, height: 120)
                        .clipShape(Circle())
                        Text(artist.name).font(.subheadline.bold())
                            .foregroundStyle(.primary).lineLimit(1)
                        Text("\(artist.songs.count) 首")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func coverImage(_ image: UIImage?, star: Bool) -> some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if star {
                ZStack {
                    Color.white
                    Image(systemName: "star.fill")
                        .font(.system(size: 54)).foregroundStyle(.red)
                }
            } else {
                ZStack {
                    LinearGradient(colors: [.pink.opacity(0.5), .purple.opacity(0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.largeTitle).foregroundStyle(.white)
                }
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct SongListPage: View {
    var title: String
    var songs: [LibrarySong]
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine

    var body: some View {
        List {
            Section {
                Button {
                    if let first = songs.first { player.play(first, in: songs) }
                } label: {
                    Label("播放全部（\(songs.count) 首）", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(songs.isEmpty)
            }
            ForEach(songs) { song in
                SongRow(song: song, store: store, player: player, list: songs)
            }
        }
        .navigationTitle(title)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }
}

// MARK: - 宝藏库

struct TreasureTab: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @ObservedObject var model: ImportModel
    @State private var gridMode = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Spacer()
                        Text("宝藏库").font(.headline)
                        Spacer()
                        CircleIconButton(symbol: gridMode ? "rectangle.grid.1x2" : "square.grid.2x2") {
                            gridMode.toggle()
                        }
                    }
                    .padding(.horizontal)
                    LazyVGrid(columns: gridMode
                              ? [GridItem(.flexible()), GridItem(.flexible())]
                              : [GridItem(.flexible())], spacing: 14) {
                        NavigationLink {
                            RecommendedPage(store: store, player: player, model: model)
                        } label: {
                            treasureCard(title: "推荐歌单", colors: [.purple, .indigo]) {
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 44)).foregroundStyle(.white)
                            }
                        }
                        NavigationLink {
                            CatalogSearchPage(store: store, player: player, model: model)
                        } label: {
                            treasureCard(title: "搜索", colors: [.teal, .green]) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("歌曲、专辑、歌单", systemImage: "magnifyingglass")
                                        .font(.caption).foregroundStyle(.white.opacity(0.9))
                                    ForEach(0..<3, id: \.self) { _ in
                                        HStack {
                                            Image(systemName: "music.note")
                                                .foregroundStyle(.white)
                                            Capsule().fill(.white.opacity(0.35))
                                                .frame(height: 8)
                                        }
                                    }
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                        NavigationLink {
                            MigrationPage(model: model)
                        } label: {
                            treasureCard(title: "歌单迁移", colors: [.gray.opacity(0.4), .gray.opacity(0.25)]) {
                                HStack(spacing: -14) {
                                    Image("PlatformSpotify")
                                        .resizable().scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipShape(Circle())
                                    Image(systemName: "music.note")
                                        .font(.system(size: 30)).foregroundStyle(.pink)
                                        .frame(width: 64, height: 64)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                                }
                            }
                        }
                        NavigationLink {
                            MergePage(store: store)
                        } label: {
                            treasureCard(title: "合并歌单", colors: [.orange, .brown]) {
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 44)).foregroundStyle(.white)
                            }
                        }
                        NavigationLink {
                            CoverWallPage(store: store, player: player)
                        } label: {
                            treasureCard(title: "音乐封面", colors: [.gray.opacity(0.4), .gray.opacity(0.25)]) {
                                LazyVGrid(columns: [GridItem(.flexible()),
                                                    GridItem(.flexible()),
                                                    GridItem(.flexible())], spacing: 4) {
                                    ForEach(Array(store.songs.prefix(6))) { song in
                                        SongCover(song: song, store: store, size: 34)
                                    }
                                }
                                .padding(.horizontal, 10)
                            }
                        }
                        NavigationLink {
                            RecordsPage(model: model)
                        } label: {
                            treasureCard(title: "导入记录", colors: [.blue, .cyan]) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 44)).foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.top, 8)
                .padding(.bottom, 150)
            }
            .navigationBarHidden(true)
            .task { if !store.loaded { await store.load() } }
        }
    }

    private func treasureCard<Content: View>(title: String, colors: [Color],
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
                .frame(maxWidth: .infinity, minHeight: 92)
            Text(title).font(.headline).foregroundStyle(.primary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: colors.map { $0.opacity(0.55) },
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22))
    }
}

/// Recommended: public catalog chart search, playable by
/// store id. No fake data: results come from the catalog.
struct RecommendedPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @ObservedObject var model: ImportModel
    @State private var songs: [LibrarySong] = []
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        List {
            if loading { ProgressView("加载推荐…") }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            ForEach(songs) { song in
                SongRow(song: song, store: store, player: player, list: songs)
            }
        }
        .navigationTitle("推荐歌单")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task {
            do {
                let found = try await model.appleMusic.search("热门歌曲")
                songs = found.map {
                    LibrarySong(id: $0.id, title: $0.title, artist: $0.artist,
                                album: $0.album,
                                duration: TimeInterval($0.durationMS) / 1000,
                                storeID: $0.idsByStorefront[AppleMusicService.preferredStorefront] ?? $0.id,
                                coverURL: $0.cover)
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

struct CatalogSearchPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @ObservedObject var model: ImportModel
    @State private var term = ""
    @State private var songs: [LibrarySong] = []
    @State private var searching = false
    @State private var error = ""
    @FocusState private var focused: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("歌曲、专辑、歌单", text: $term)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    Button(searching ? "搜…" : "搜索") {
                        focused = false
                        Task { await search() }
                    }
                    .disabled(searching || term.isEmpty)
                }
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            }
            ForEach(songs) { song in
                SongRow(song: song, store: store, player: player, list: songs)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = false }
            }
        }
        .navigationTitle("搜索")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        do {
            let found = try await model.appleMusic.search(term)
            songs = found.map {
                LibrarySong(id: $0.id, title: $0.title, artist: $0.artist,
                            album: $0.album,
                            duration: TimeInterval($0.durationMS) / 1000,
                            storeID: $0.idsByStorefront[AppleMusicService.preferredStorefront] ?? $0.id,
                            coverURL: $0.cover)
            }
            error = songs.isEmpty ? "没搜到" : ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct MergePage: View {
    @ObservedObject var store: LibraryStore
    @State private var selected: Set<UInt64> = []
    @State private var name = "合并歌单"
    @State private var busy = false
    @State private var result = ""
    @State private var error = ""

    var body: some View {
        List {
            Section("选要合并的歌单（至少两个）") {
                ForEach(store.playlists) { playlist in
                    Button {
                        if selected.contains(playlist.id) {
                            selected.remove(playlist.id)
                        } else {
                            selected.insert(playlist.id)
                        }
                    } label: {
                        HStack {
                            Image(systemName: selected.contains(playlist.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(playlist.id) ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading) {
                                Text(playlist.name).foregroundStyle(.primary)
                                Text("\(playlist.songs.count) 首")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("新歌单名") {
                TextField("合并歌单", text: $name)
                Button(busy ? "合并中…" : "合并成一个歌单") {
                    Task { await merge() }
                }
                .disabled(busy || selected.count < 2 || name.isEmpty)
                if !result.isEmpty { Text(result).foregroundStyle(.green) }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("合并歌单")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task { if !store.loaded { await store.load() } }
    }

    private func merge() async {
        busy = true
        defer { busy = false }
        error = ""
        result = ""
        do {
            let chosen = store.playlists.filter { selected.contains($0.id) }
            let outcome = try await store.mergePlaylists(chosen, name: name)
            result = "「\(name)」已建好：加入 \(outcome.added) 首"
                + (outcome.skipped > 0 ? "，跳过 \(outcome.skipped) 首（重复或缺曲库 id）" : "")
            selected = []
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CoverWallPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var picked: LibrarySong?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                GridItem(.flexible())], spacing: 10) {
                ForEach(store.songs) { song in
                    Button { picked = song } label: {
                        SongCover(song: song, store: store, size: 104)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            .padding(.bottom, 150)
        }
        .navigationTitle("音乐封面")
        .task { if !store.loaded { await store.load() } }
        .sheet(item: $picked) { song in
            VStack(spacing: 16) {
                SongCover(song: song, store: store, size: 260)
                Text(song.title).font(.headline)
                Text("\(song.artist) · \(song.album)")
                    .font(.caption).foregroundStyle(.secondary)
                if let image = store.artwork(for: song) {
                    ShareLink(item: Image(uiImage: image),
                              preview: SharePreview(song.title,
                                                    image: Image(uiImage: image))) {
                        Label("保存 / 分享封面", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Text("这首没有封面图").font(.caption).foregroundStyle(.secondary)
                }
                Button("播放这首") {
                    player.play(song, in: store.songs)
                    picked = nil
                }
                Spacer()
            }
            .padding()
            .presentationDetents([.medium, .large])
        }
    }
}

// MARK: - 音乐回忆

struct MemoriesTab: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        CircleIconButton(symbol: "slider.horizontal.3")
                        Spacer()
                        Text("音乐回忆").font(.headline)
                        Spacer()
                        CircleIconButton(symbol: "square.and.arrow.up")
                    }
                    .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("我的资料库").font(.title3.bold())
                            .foregroundStyle(.cyan)
                        HStack {
                            stat("\(store.songs.count)", "歌曲")
                            stat("\(store.albums.count)", "专辑")
                            stat("\(store.artists.count)", "艺人")
                            stat("\(store.playlists.count)", "歌单")
                        }
                    }
                    .padding(16)
                    .background(LinearGradient(colors: [.teal.opacity(0.35), .blue.opacity(0.2)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 22))
                    .padding(.horizontal)

                    memorySection(title: "最近播放", songs: Array(store.recentlyPlayed.prefix(12)),
                                  colors: [.blue.opacity(0.3), .purple.opacity(0.3)])
                    memorySection(title: "最爱歌曲", songs: Array(store.favorites.prefix(12)),
                                  colors: [.pink.opacity(0.35), .purple.opacity(0.25)])
                }
                .padding(.top, 8)
                .padding(.bottom, 150)
            }
            .navigationBarHidden(true)
            .task { if !store.loaded { await store.load() } }
            .refreshable { await store.load() }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.cyan)
        }
        .frame(maxWidth: .infinity)
    }

    private func memorySection(title: String, songs: [LibrarySong],
                               colors: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                SongListPage(title: title, songs: songs, store: store, player: player)
            } label: {
                HStack {
                    Text(title).font(.title3.bold()).foregroundStyle(.cyan)
                    Image(systemName: "chevron.right").foregroundStyle(.cyan)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            if songs.isEmpty {
                Text("还没有数据，播几首再回来看看。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(songs) { song in
                            Button { player.play(song, in: songs) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    SongCover(song: song, store: store, size: 104)
                                    Text(song.title).font(.caption.bold())
                                        .foregroundStyle(.primary).lineLimit(1)
                                        .frame(width: 104, alignment: .leading)
                                    Text(song.artist).font(.caption2)
                                        .foregroundStyle(.secondary).lineLimit(1)
                                        .frame(width: 104, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(LinearGradient(colors: colors, startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal)
    }
}

// MARK: - 播放页

struct PlayerPage: View {
    @ObservedObject var player: PlayerEngine
    @ObservedObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showLyrics = false
    @State private var lines: [LyricLine] = []
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        ZStack {
            background
            VStack(spacing: 18) {
                Capsule().fill(.secondary.opacity(0.5))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)
                if showLyrics {
                    lyricsView
                } else {
                    coverView
                }
                controls
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .task(id: player.current?.id) {
            lines = []
            guard let song = player.current else { return }
            lines = await LyricsFetcher.fetch(
                title: song.title, artist: song.artist, duration: song.duration)
        }
        .gesture(DragGesture(minimumDistance: 60).onEnded { value in
            if value.translation.height > 80 { dismiss() }
        })
    }

    private var background: some View {
        ZStack {
            Color.black
            if let song = player.current, let image = store.artwork(for: song) {
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .blur(radius: 60)
                    .opacity(0.55)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var coverView: some View {
        if let song = player.current {
            VStack(spacing: 20) {
                SongCover(song: song, store: store, size: 320)
                    .shadow(radius: 24)
                    .scaleEffect(player.isPlaying ? 1 : 0.92)
                    .animation(.spring(response: 0.45, dampingFraction: 0.8),
                               value: player.isPlaying)
                    .onTapGesture { showLyrics = true }
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.title).font(.title3.bold()).lineLimit(1)
                        Text(song.artist).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    CircleIconButton(symbol: song.rating >= 4 ? "star.fill" : "star")
                    CircleIconButton(symbol: "repeat")
                }
            }
        }
        Spacer()
    }

    private var currentLineIndex: Int {
        guard !lines.isEmpty, lines[0].time >= 0 else { return -1 }
        var index = -1
        for (offset, line) in lines.enumerated() where line.time <= player.position {
            index = offset
        }
        return index
    }

    @ViewBuilder
    private var lyricsView: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                SongCover(song: song, store: store, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.headline).lineLimit(1)
                    Text(song.artist).font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                CircleIconButton(symbol: "star")
                CircleIconButton(symbol: "repeat")
            }
            .onTapGesture { showLyrics = false }
        }
        if lines.isEmpty {
            Spacer()
            Text("没找到歌词").foregroundStyle(.secondary)
            Spacer()
        } else {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(lines) { line in
                            lyricText(line)
                                .id(line.id)
                                .onTapGesture {
                                    if line.time >= 0 { player.seek(line.time) }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 40)
                }
                .onChange(of: currentLineIndex) { index in
                    if index >= 0 {
                        withAnimation { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        }
    }

    /// Current line highlighted word by word across its span
    /// (Chinese per character, other text per word).
    private func lyricText(_ line: LyricLine) -> some View {
        let isCurrent = line.id == currentLineIndex
        let isPast = currentLineIndex >= 0 && line.id < currentLineIndex
        return Text(attributed(line, isCurrent: isCurrent))
            .font(.system(size: isCurrent ? 30 : 24, weight: .bold))
            .foregroundStyle(isCurrent ? AnyShapeStyle(.primary)
                             : isPast ? AnyShapeStyle(Color.secondary.opacity(0.6))
                             : AnyShapeStyle(.secondary))
            .animation(.easeInOut(duration: 0.25), value: isCurrent)
    }

    private func attributed(_ line: LyricLine, isCurrent: Bool) -> AttributedString {
        var result = AttributedString(line.text)
        guard isCurrent, line.time >= 0 else { return result }
        let nextTime = lines.first(where: { $0.id == line.id + 1 })?.time
            ?? (line.time + 4)
        let span = max(nextTime - line.time, 0.5)
        let progress = min(max((player.position - line.time) / span, 0), 1)
        let cut = Int(Double(line.text.count) * progress)
        if cut > 0 {
            let end = result.index(result.startIndex, offsetByCharacters: cut)
            result[result.startIndex..<end].foregroundColor = .pink
        }
        return result
    }

    @ViewBuilder
    private var controls: some View {
        if let song = player.current {
            VStack(spacing: 14) {
                VStack(spacing: 4) {
                    Slider(value: Binding(
                        get: { scrubbing ? scrubValue : player.position },
                        set: { scrubValue = $0 }),
                           in: 0...max(song.duration, 1),
                           onEditingChanged: { editing in
                               scrubbing = editing
                               if !editing { player.seek(scrubValue) }
                           })
                    HStack {
                        Text(timeText(scrubbing ? scrubValue : player.position))
                        Spacer()
                        Text(song.album).lineLimit(1)
                        Spacer()
                        Text(timeText(song.duration))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 44) {
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill").font(.title)
                    }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 44))
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.title)
                    }
                }
                .foregroundStyle(.primary)
                HStack {
                    Button { showLyrics.toggle() } label: {
                        Image(systemName: "quote.bubble.fill")
                    }
                    Spacer()
                    if !player.error.isEmpty {
                        Text(player.error).font(.caption).foregroundStyle(.red)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}
