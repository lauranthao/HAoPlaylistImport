import Photos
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
    @State private var sortByCount = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Menu {
                            Button("刷新资料库", systemImage: "arrow.clockwise") {
                                Task { await store.load() }
                            }
                            Button("随机播放全部", systemImage: "shuffle") {
                                if let song = store.songs.randomElement() {
                                    player.shuffle = true
                                    player.play(song, in: store.songs)
                                }
                            }
                            Toggle("按歌曲数排序", isOn: $sortByCount)
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.headline).foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .background(Color.secondary.opacity(0.16), in: Circle())
                        }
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
                        Text(store.note).font(.caption).foregroundStyle(.secondary)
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
            ForEach(sortByCount ? store.playlists.sorted { $0.songs.count > $1.songs.count } : store.playlists) { playlist in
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
            ForEach(sortByCount ? store.albums.sorted { $0.songs.count > $1.songs.count } : store.albums) { album in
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
            ForEach(sortByCount ? store.artists.sorted { $0.songs.count > $1.songs.count } : store.artists) { artist in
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
                HStack(spacing: 10) {
                    Button {
                        if let first = songs.first {
                            player.shuffle = false
                            player.play(first, in: songs)
                        }
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        if let song = songs.randomElement() {
                            player.shuffle = true
                            player.play(song, in: songs)
                        }
                    } label: {
                        Label("随机播放", systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .disabled(songs.isEmpty)
                Text("\(songs.count) 首 · 总时长 \(timeText(songs.reduce(0) { $0 + $1.duration }))")
                    .font(.caption).foregroundStyle(.secondary)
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

/// 推荐歌单: real most-played charts per storefront
/// (Apple Marketing Tools), songs playable by store id,
/// albums open their track list. Region switchable;
/// defaults to the account storefront.
struct RecommendedPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @ObservedObject var model: ImportModel
    @State private var region = AppleMusicService.preferredStorefront
    @State private var kind = 0
    @State private var songs: [LibrarySong] = []
    @State private var albums: [CatalogAlbum] = []
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        List {
            Section {
                Picker("榜单", selection: $kind) {
                    Text("热门歌曲").tag(0)
                    Text("热门专辑").tag(1)
                }
                .pickerStyle(.segmented)
                Picker("地区", selection: $region) {
                    ForEach(Catalog.regions, id: \.code) { entry in
                        Text(entry.name).tag(entry.code)
                    }
                }
                .pickerStyle(.segmented)
                if loading { ProgressView("加载榜单…") }
                if !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.red)
                    Button("重试") { Task { await load() } }
                }
            }
            if kind == 0 {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    HStack(spacing: 10) {
                        Text("\(index + 1)").font(.headline.bold())
                            .foregroundStyle(index < 3 ? .pink : .secondary)
                            .frame(width: 28)
                        SongRow(song: song, store: store,
                                player: player, list: songs)
                    }
                }
            } else {
                ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                    NavigationLink {
                        AlbumTracksPage(album: album, region: region,
                                        store: store, player: player)
                    } label: {
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.headline.bold())
                                .foregroundStyle(index < 3 ? .pink : .secondary)
                                .frame(width: 28)
                            AsyncImage(url: album.coverURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else { Color.pink.opacity(0.14) }
                            }
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title).font(.subheadline.bold())
                                    .lineLimit(1)
                                Text("\(album.artist)\(album.year > 0 ? " · \(album.year)" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("推荐歌单")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task(id: "\(region)-\(kind)") { await load() }
    }

    private func load() async {
        loading = true
        error = ""
        do {
            if kind == 0 {
                songs = try await Catalog.chartSongs(country: region)
            } else {
                albums = try await Catalog.chartAlbums(country: region)
            }
        } catch {
            self.error = "榜单加载失败，检查网络后再试"
        }
        loading = false
    }
}

struct AlbumTracksPage: View {
    var album: CatalogAlbum
    var region: String
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var songs: [LibrarySong] = []
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    AsyncImage(url: album.coverURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else { Color.pink.opacity(0.14) }
                    }
                    .frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    Text(album.title).font(.headline)
                        .multilineTextAlignment(.center)
                    Text("\(album.artist)\(album.year > 0 ? " · \(album.year)" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        if let first = songs.first {
                            player.play(first, in: songs)
                        }
                    } label: {
                        Label("播放全部（\(songs.count) 首）",
                              systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(songs.isEmpty)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                if loading { ProgressView("加载歌曲…") }
                if !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            ForEach(songs) { song in
                SongRow(song: song, store: store, player: player, list: songs)
            }
        }
        .navigationTitle("专辑")
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task {
            do {
                songs = try await Catalog.albumTracks(album, country: region)
                if songs.isEmpty { error = "这张专辑在该区读不到歌曲" }
            } catch {
                self.error = "歌曲加载失败，检查网络后再试"
            }
            loading = false
        }
    }
}

struct ArtistCatalogPage: View {
    var artist: CatalogArtist
    var region: String
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var songs: [LibrarySong] = []
    @State private var albums: [CatalogAlbum] = []
    @State private var loading = true

    var body: some View {
        List {
            if loading { ProgressView("加载…") }
            if !songs.isEmpty {
                Section("热门歌曲") {
                    ForEach(songs) { song in
                        SongRow(song: song, store: store,
                                player: player, list: songs)
                    }
                }
            }
            if !albums.isEmpty {
                Section("专辑") {
                    ForEach(albums) { album in
                        NavigationLink {
                            AlbumTracksPage(album: album, region: region,
                                            store: store, player: player)
                        } label: {
                            HStack(spacing: 10) {
                                AsyncImage(url: album.coverURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else { Color.pink.opacity(0.14) }
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.title)
                                        .font(.subheadline.bold()).lineLimit(1)
                                    Text(album.year > 0 ? "\(album.year)" : "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            if !loading, songs.isEmpty, albums.isEmpty {
                Text("该区读不到这位艺人的作品")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(artist.name)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
        .task {
            songs = (try? await Catalog.artistSongs(artist,
                                                    country: region)) ?? []
            albums = (try? await Catalog.artistAlbums(artist,
                                                      country: region)) ?? []
            loading = false
        }
    }
}

struct CatalogSearchPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @ObservedObject var model: ImportModel
    @State private var term = ""
    @State private var kind = 0
    @State private var region = AppleMusicService.preferredStorefront
    @State private var songs: [LibrarySong] = []
    @State private var albums: [CatalogAlbum] = []
    @State private var artists: [CatalogArtist] = []
    @State private var searching = false
    @State private var error = ""
    @FocusState private var focused: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("歌曲、专辑、艺人", text: $term)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    Button(searching ? "搜…" : "搜索") {
                        focused = false
                        Task { await search() }
                    }
                    .disabled(searching || term.isEmpty)
                }
                Picker("类型", selection: $kind) {
                    Text("歌曲").tag(0)
                    Text("专辑").tag(1)
                    Text("艺人").tag(2)
                }
                .pickerStyle(.segmented)
                .onChange(of: kind) {
                    if !term.isEmpty { Task { await search() } }
                }
                Picker("地区", selection: $region) {
                    ForEach(Catalog.regions, id: \.code) { entry in
                        Text(entry.name).tag(entry.code)
                    }
                }
                .pickerStyle(.segmented)
                Text("歌单搜索公开接口不开放，当前搜不了；找歌单可看推荐歌单榜单。")
                    .font(.caption).foregroundStyle(.secondary)
                if !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            if kind == 0 {
                ForEach(songs) { song in
                    SongRow(song: song, store: store,
                            player: player, list: songs)
                }
            } else if kind == 1 {
                ForEach(albums) { album in
                    NavigationLink {
                        AlbumTracksPage(album: album, region: region,
                                        store: store, player: player)
                    } label: {
                        HStack(spacing: 10) {
                            AsyncImage(url: album.coverURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else { Color.pink.opacity(0.14) }
                            }
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title).font(.subheadline.bold())
                                    .lineLimit(1)
                                Text("\(album.artist)\(album.year > 0 ? " · \(album.year)" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } else {
                ForEach(artists) { artist in
                    NavigationLink {
                        ArtistCatalogPage(artist: artist, region: region,
                                          store: store, player: player)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title).foregroundStyle(.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artist.name).font(.subheadline.bold())
                                Text(artist.genre).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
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
        error = ""
        do {
            switch kind {
            case 1:
                albums = try await Catalog.searchAlbums(term, country: region)
                if albums.isEmpty { error = "没搜到专辑" }
            case 2:
                artists = try await Catalog.searchArtists(term, country: region)
                if artists.isEmpty { error = "没搜到艺人" }
            default:
                let found = try await model.appleMusic.search(term)
                songs = found.map {
                    LibrarySong(
                        id: $0.id, title: $0.title, artist: $0.artist,
                        album: $0.album,
                        duration: TimeInterval($0.durationMS) / 1000,
                        storeID: $0.idsByStorefront[
                            AppleMusicService.preferredStorefront] ?? $0.id,
                        coverURL: $0.cover)
                }
                if songs.isEmpty { error = "没搜到" }
            }
        } catch {
            self.error = "搜索失败，检查网络后再试"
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
    @State private var filter = ""

    private var shown: [LibraryPlaylist] {
        filter.isEmpty ? store.playlists
            : store.playlists.filter {
                $0.name.localizedCaseInsensitiveContains(filter)
            }
    }
    private var preview: (unique: Int, duplicate: Int, noID: Int) {
        var seen = Set<String>(); var dup = 0; var noID = 0
        for playlist in store.playlists where selected.contains(playlist.id) {
            for song in playlist.songs {
                if song.storeID.isEmpty || song.storeID == "0" { noID += 1 }
                else if !seen.insert(song.storeID).inserted { dup += 1 }
            }
        }
        return (seen.count, dup, noID)
    }

    var body: some View {
        List {
            Section("选要合并的歌单（至少两个）") {
                TextField("搜歌单", text: $filter)
                HStack {
                    Button("全选") {
                        selected = Set(store.playlists.map(\.id))
                    }
                    Spacer()
                    Button("清空") { selected = [] }
                }
                ForEach(shown) { playlist in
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
                if store.loaded, store.playlists.isEmpty {
                    Text("资料库里还没有歌单，先迁移一个再合并。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("新歌单名") {
                TextField("合并歌单", text: $name)
                if selected.count >= 2 {
                    Text("合并后 \(preview.unique) 首"
                         + (preview.duplicate > 0 ? "，重复 \(preview.duplicate) 首会跳过" : "")
                         + (preview.noID > 0 ? "，\(preview.noID) 首缺曲库 id 加不了" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if store.playlists.contains(where: { $0.name == name }) {
                    Text("已有同名歌单，合并会再建一个同名的。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(busy ? "合并中…" : "合并成一个歌单") {
                    Task { await merge() }
                }
                .disabled(busy || selected.count < 2 || name.isEmpty
                          || preview.unique == 0)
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
            self.error = (error as? LocalizedError)?.errorDescription
                ?? "合并没成功：\(error.localizedDescription)"
        }
    }
}

struct CoverWallPage: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var picked: LibrarySong?
    @State private var filter = ""

    /// One cover per album, not per song.
    private var covers: [LibrarySong] {
        var seen = Set<String>()
        var list: [LibrarySong] = []
        for song in store.songs {
            let key = "\(song.album)|\(song.artist)"
            if seen.insert(key).inserted { list.append(song) }
        }
        if filter.isEmpty { return list }
        return list.filter {
            $0.album.localizedCaseInsensitiveContains(filter)
                || $0.artist.localizedCaseInsensitiveContains(filter)
                || $0.title.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                TextField("搜专辑 / 艺人", text: $filter)
                    .textFieldStyle(.roundedBorder)
                if covers.isEmpty {
                    Text(store.loaded
                         ? "资料库里还没有封面，先导入或添加几首歌。"
                         : "读取资料库中…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                    GridItem(.flexible())], spacing: 10) {
                    ForEach(covers) { song in
                        Button { picked = song } label: {
                            VStack(spacing: 4) {
                                SongCover(song: song, store: store, size: 104)
                                Text(song.album.isEmpty ? song.title : song.album)
                                    .font(.caption2).foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 104)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding()
            .padding(.bottom, 150)
        }
        .navigationTitle("音乐封面")
        .task { if !store.loaded { await store.load() } }
        .sheet(item: $picked) { song in
            CoverDetail(song: song, store: store, player: player)
        }
    }
}

struct CoverDetail: View {
    var song: LibrarySong
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var note = ""
    @State private var saving = false

    var body: some View {
        VStack(spacing: 16) {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 280, height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                SongCover(song: song, store: store, size: 280)
            }
            Text(song.album.isEmpty ? song.title : song.album)
                .font(.headline).multilineTextAlignment(.center)
            Text("\(song.artist) · \(song.title)")
                .font(.caption).foregroundStyle(.secondary)
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if let image {
                Button {
                    Task { await save(image) }
                } label: {
                    Label(saving ? "保存中…" : "保存到相册",
                          systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving)
                ShareLink(item: Image(uiImage: image),
                          preview: SharePreview(song.title,
                                                image: Image(uiImage: image))) {
                    Label("分享封面", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Button("播放这首") {
                player.play(song, in: store.songs)
                dismiss()
            }
            Spacer()
        }
        .padding()
        .presentationDetents([.medium, .large])
        .task { await loadHighRes() }
    }

    private func loadHighRes() async {
        if let url = song.coverURL {
            let high = URL(string: url.absoluteString.replacingOccurrences(
                of: "600x600", with: "1200x1200")
                .replacingOccurrences(of: "100x100", with: "1200x1200"))
            if let high, let data = try? await Net.data(high),
               let loaded = UIImage(data: data) {
                image = loaded
                return
            }
        }
        image = store.artwork(for: song)
        if image == nil { note = "这首没有封面图" }
    }

    private func save(_ image: UIImage) async {
        saving = true
        defer { saving = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            note = "相册没授权，到系统设置里打开照片权限"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            note = "已保存到相册"
        } catch {
            note = "保存失败，稍后再试"
        }
    }
}

// MARK: - 音乐回忆

struct MemoriesTab: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var player: PlayerEngine
    @State private var showTop = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Menu {
                            Button("最近播放", systemImage: "clock") {
                                showTop = false
                            }
                            Button("播放最多", systemImage: "flame") {
                                showTop = true
                            }
                            Button("刷新", systemImage: "arrow.clockwise") {
                                Task { await store.load() }
                            }
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.headline).foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .background(Color.secondary.opacity(0.16),
                                            in: Circle())
                        }
                        Spacer()
                        Text("音乐回忆").font(.headline)
                        Spacer()
                        ShareLink(item: summaryText) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.headline).foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .background(Color.secondary.opacity(0.16),
                                            in: Circle())
                        }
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

                    statsCard
                    memorySection(title: showTop ? "播放最多" : "最近播放",
                                  songs: Array((showTop ? store.favorites
                                                : store.recentlyPlayed).prefix(12)),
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

    private var totalPlays: Int { store.songs.reduce(0) { $0 + $1.playCount } }
    private var totalDuration: TimeInterval {
        store.songs.reduce(0) { $0 + $1.duration }
    }
    private var topArtist: (name: String, plays: Int)? {
        var counts: [String: Int] = [:]
        for song in store.songs where !song.artist.isEmpty {
            counts[song.artist, default: 0] += max(song.playCount, 1)
        }
        return counts.max { $0.value < $1.value }
            .map { ($0.key, $0.value) }
    }
    private var topGenre: String? {
        var counts: [String: Int] = [:]
        for song in store.songs where !song.genre.isEmpty {
            counts[song.genre, default: 0] += 1
        }
        return counts.max { $0.value < $1.value }?.key
    }
    /// Weighted average release year -> 音乐年龄 decade.
    private var musicAge: (decade: String, share: Int)? {
        let dated = store.songs.filter { $0.year > 1900 }
        guard dated.count >= 5 else { return nil }
        var counts: [Int: Int] = [:]
        for song in dated {
            counts[song.year / 10 * 10, default: 0] += max(song.playCount, 1)
        }
        let total = counts.values.reduce(0, +)
        guard let top = counts.max(by: { $0.value < $1.value }), total > 0
        else { return nil }
        return ("\(top.key) 年代", top.value * 100 / total)
    }
    private var summaryText: String {
        var lines = ["我的音乐回忆",
                     "资料库 \(store.songs.count) 首 · \(store.albums.count) 专辑 · \(store.artists.count) 艺人 · \(store.playlists.count) 歌单",
                     "累计播放 \(totalPlays) 次"]
        if let top = topArtist { lines.append("最常听：\(top.name)") }
        if let age = musicAge {
            lines.append("音乐年龄：\(age.decade)（\(age.share)%）")
        }
        return lines.joined(separator: "\n")
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("听歌统计").font(.title3.bold()).foregroundStyle(.pink)
            HStack {
                stat("\(totalPlays)", "累计播放")
                stat(String(format: "%.1f 小时", totalDuration / 3600),
                     "资料库时长")
                stat("\(store.favorites.count)", "最爱歌曲")
            }
            if let top = topArtist {
                LabeledContent("最常听艺人",
                               value: "\(top.name) · \(top.plays) 次")
                    .font(.subheadline)
            }
            if let genre = topGenre {
                LabeledContent("最常听风格", value: genre)
                    .font(.subheadline)
            }
            if let age = musicAge {
                LabeledContent("音乐年龄",
                               value: "\(age.decade) · \(age.share)%")
                    .font(.subheadline)
            } else if store.loaded {
                Text("音乐年龄：样本不足（有年份的歌太少）")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(LinearGradient(
            colors: [.pink.opacity(0.25), .orange.opacity(0.18)],
            startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal)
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
                    CircleIconButton(symbol: player.isStarred(song)
                                     ? "star.fill" : "star") {
                        player.toggleStar(song)
                    }
                    CircleIconButton(symbol: player.repeatMode == .one
                                     ? "repeat.1" : "repeat") {
                        player.cycleRepeat()
                    }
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
                CircleIconButton(symbol: player.isStarred(song)
                                 ? "star.fill" : "star") {
                    player.toggleStar(song)
                }
                CircleIconButton(symbol: player.repeatMode == .one
                                 ? "repeat.1" : "repeat") {
                    player.cycleRepeat()
                }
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
                    Text(player.repeatMode == .off ? ""
                         : player.repeatMode.rawValue)
                        .font(.caption)
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(player.shuffle
                                             ? AnyShapeStyle(.pink)
                                             : AnyShapeStyle(.secondary))
                    }
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}
