import SwiftUI
import UIKit

struct MatchRow: Identifiable {
    var id: UUID { source.id }
    var source: SourceSong
    var matched: CatalogSong?
    var tier = 0
    var score = 0
    var searchFailed = false
    var unmatchedReason = ""
    var skipped = false
    var manual = false
    var addFailedReason = ""
}

/// One finished import, kept on device so the songs that
/// did not make it can be retried without re-pasting the
/// link. Unmatched songs retry matching; songs that
/// matched but failed to join keep their match.
struct ImportRecord: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var playlistName: String
    var platformName: String
    var total: Int
    var added: Int
    var failed: Int
    var unmatched: Int
    var retrySongs: [RetrySong]

    struct RetrySong: Codable {
        var source: SourceSong
        var matched: CatalogSong?
        var score: Int
        var reason: String
    }
}

@MainActor
final class ImportModel: ObservableObject {
    @Published var input = ""
    @Published var busy = false
    /// True from reading the playlist through matching, so
    /// the stop button is live (and visible) the whole run,
    /// not only once rows exist.
    @Published var isMatching = false
    @Published var stopping = false
    @Published var stage = ""
    @Published var error = ""
    @Published var playlistName = ""
    @Published var platformName = ""
    @Published var rows: [MatchRow] = []
    @Published var result = ""
    @Published var progressDone = 0
    @Published var progressTotal = 0
    @Published var records: [ImportRecord] = []
    /// Matches scoring below this are not auto-accepted.
    @Published var minScore: Int = UserDefaults.standard.object(forKey: "minScore") as? Int ?? 60 {
        didSet { UserDefaults.standard.set(minScore, forKey: "minScore") }
    }

    let appleMusic = AppleMusicService()

    init() { records = Self.loadRecords() }

    private static var recordsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("import-records.json")
    }

    private static func loadRecords() -> [ImportRecord] {
        guard let data = try? Data(contentsOf: recordsURL),
              let list = try? JSONDecoder().decode([ImportRecord].self, from: data)
        else { return [] }
        return list
    }

    private func saveRecords() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: Self.recordsURL, options: .atomic)
        }
    }

    func deleteRecord(_ record: ImportRecord) {
        records.removeAll { $0.id == record.id }
        saveRecords()
    }

    /// Restore the unsuccessful songs of a past import:
    /// unmatched ones go back to matching, add-failed ones
    /// keep their match and only need creating again.
    func retry(_ record: ImportRecord) {
        error = ""
        result = ""
        playlistName = record.playlistName
        platformName = record.platformName
        rows = record.retrySongs.map { item in
            var row = MatchRow(source: item.source)
            row.matched = item.matched
            row.score = item.score
            row.unmatchedReason = item.matched == nil ? item.reason : ""
            row.addFailedReason = item.matched == nil ? "" : item.reason
            return row
        }
        stage = "已恢复 \(rows.count) 首未成功的歌：点开始匹配补未匹配的，再建歌单"
    }

    /// Raising the bar moves weak auto-matches back to
    /// unmatched; manual picks are the user's call and stay.
    func applyMinScore() {
        for index in rows.indices
        where rows[index].matched != nil && !rows[index].manual
            && rows[index].score < minScore {
            rows[index].matched = nil
            rows[index].unmatchedReason =
                "匹配分 \(rows[index].score) 低于最低 \(minScore)，未自动对上（可手动选）"
            rows[index].score = 0
            rows[index].tier = 0
        }
    }

    private var cancelRequested = false
    /// The running import/match/create work. Holding the
    /// handle is what makes stopping real: cancelling it
    /// cancels the in-flight catalog requests instead of
    /// waiting for the current songs to finish searching.
    private var workTask: Task<Void, Never>?

    var matchedRows: [MatchRow] { rows.filter { $0.matched != nil && !$0.skipped } }
    var unmatchedRows: [MatchRow] { rows.filter { $0.matched == nil && !$0.skipped } }
    var failedRows: [MatchRow] { rows.filter { $0.searchFailed && $0.matched == nil && !$0.skipped } }

    func startRun() {
        guard workTask == nil else { return }
        cancelRequested = false
        workTask = Task { await run(); workTask = nil }
    }

    func startMatching() {
        guard workTask == nil else { return }
        cancelRequested = false
        workTask = Task { await matchAll(); workTask = nil }
    }

    func startCreate() {
        guard workTask == nil else { return }
        workTask = Task { await create(); workTask = nil }
    }

    /// Stop now, not after the current songs finish: flag
    /// for the loop, cancel the task so in-flight searches
    /// abort, and say so immediately.
    func cancelMatching() {
        guard busy, !stopping else { return }
        cancelRequested = true
        stopping = true
        stage = "正在停止…"
        workTask?.cancel()
    }
    var skippedRows: [MatchRow] { rows.filter { $0.skipped } }

    /// Unmatched breakdown by reason, biggest first.
    var reasonCounts: [(reason: String, count: Int)] {
        var counts: [String: Int] = [:]
        for row in unmatchedRows where !row.searchFailed && !row.unmatchedReason.isEmpty {
            counts[row.unmatchedReason, default: 0] += 1
        }
        return counts.map { (reason: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }

    func run() async {
        error = ""
        result = ""
        rows = []
        busy = true
        isMatching = true
        defer { busy = false; isMatching = false; stopping = false }
        do {
            stage = "读取歌单…"
            let playlist = try await PlaylistParser.parse(input)
            playlistName = playlist.name
            platformName = playlist.platform.rawValue
            rows = playlist.songs.map { MatchRow(source: $0) }
            if playlist.dropped > 0 {
                stage = "歌单读到 \(playlist.songs.count) 首，\(playlist.dropped) 首读不到"
            }
            if Task.isCancelled || cancelRequested {
                stage = "已停止"
                return
            }
            guard appleMusic.authorized else {
                stage = "歌单读到了，先授权 Apple Music 再匹配"
                return
            }
            await matchAll()
        } catch {
            if Task.isCancelled || error is CancellationError {
                self.error = ""
                stage = "已停止"
            } else {
                self.error = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                stage = ""
            }
        }
    }

    /// Three searches in flight: fast enough for a
    /// 1510-song list, slow enough to stay under catalog
    /// rate limits. Search failures are counted apart from
    /// genuine non-matches, and a run where the first
    /// searches all fail stops early with the real error
    /// instead of grinding through the whole list.
    func matchAll() async {
        busy = true
        isMatching = true
        defer { busy = false; isMatching = false; stopping = false }
        // cancelRequested is cleared by startRun/startMatching,
        // not here: a stop pressed while the playlist was
        // still being read must still stop the matching.
        if cancelRequested || Task.isCancelled {
            stage = "已停止匹配：\(matchedRows.count) 首对上，可再点开始匹配继续"
            return
        }
        let pending = rows.indices.filter { rows[$0].matched == nil && !rows[$0].skipped }
        // Snapshot sources before the task group: its body
        // closure is not main-actor isolated, so reading
        // `rows` inside it does not compile under Swift 6.
        let pendingItems = pending.map { ($0, rows[$0].source) }
        let service = appleMusic
        let minScore = self.minScore
        var done = 0
        var failures = 0
        var firstError = ""
        var stopped = ""
        var iterator = pendingItems.makeIterator()
        await withTaskGroup(of: (Int, MatchOutcome).self) { @MainActor group in
            func enqueue() {
                guard let (index, source) = iterator.next() else { return }
                group.addTask { (index, await service.match(source, minScore: minScore)) }
            }
            for _ in 0..<min(3, pending.count) { enqueue() }
            while let (index, outcome) = await group.next() {
                if case .cancelled = outcome {
                    stopped = "已停止"
                    group.cancelAll()
                    break
                }
                done += 1
                switch outcome {
                case .matched(let song, let tier, let score):
                    rows[index].matched = song
                    rows[index].tier = tier
                    rows[index].score = score
                    rows[index].searchFailed = false
                    rows[index].unmatchedReason = ""
                case .unmatched(let reason):
                    rows[index].searchFailed = false
                    rows[index].unmatchedReason = reason
                case .failed(let message):
                    rows[index].searchFailed = true
                    failures += 1
                    if firstError.isEmpty { firstError = message }
                case .cancelled:
                    break
                }
                progressDone = done; progressTotal = pending.count
                stage = "匹配中 \(done)/\(pending.count)，已对上 \(matchedRows.count) 首"
                if cancelRequested || Task.isCancelled {
                    stopped = "已停止"
                    group.cancelAll()
                    break
                }
                if failures >= 5, matchedRows.isEmpty, done <= 8 {
                    stopped = "曲库搜索一直失败，先停了：\(firstError)"
                    group.cancelAll()
                    break
                }
                enqueue()
            }
        }
        if stopped == "已停止" {
            error = ""
            stage = "已停止匹配：\(matchedRows.count) 首对上，还剩 \(unmatchedRows.count) 首没匹配，可再点开始匹配继续"
            return
        }
        if !stopped.isEmpty {
            error = stopped
            stage = "匹配停下：\(matchedRows.count) 首对上，\(failedRows.count) 首搜索失败"
            return
        }
        stage = "匹配完成：\(matchedRows.count) 首对上，\(unmatchedRows.count - failedRows.count) 首没对上"
            + (failedRows.isEmpty ? "" : "，\(failedRows.count) 首搜索失败（可再点开始匹配重试）")
    }

    func create() async {
        error = ""
        result = ""
        busy = true
        defer { busy = false }
        let matched = matchedRows
        let items: [(source: SourceSong, matched: CatalogSong)] =
            matched.compactMap { row in
                row.matched.map { (source: row.source, matched: $0) }
            }
        guard !items.isEmpty else {
            error = "没有已匹配的歌曲"
            return
        }
        do {
            let outcome = try await appleMusic.createPlaylist(
                name: playlistName.isEmpty ? "导入歌单" : playlistName,
                items: items
            ) { done, total in
                Task { @MainActor in self.progressDone = done; self.progressTotal = total; self.stage = "加入 Apple Music \(done)/\(total)" }
            }
            stage = ""
            // Mark each failed row with its real reason.
            for (itemIndex, reason) in outcome.failedItems
            where matched.indices.contains(itemIndex) {
                if let rowIndex = rows.firstIndex(where: { $0.id == matched[itemIndex].id }) {
                    rows[rowIndex].addFailedReason = reason
                }
            }
            var text = "歌单「\(playlistName)」已建好：成功 \(outcome.added) 首"
                + (outcome.failed > 0 ? "，失败 \(outcome.failed) 首" : "")
                + (unmatchedRows.isEmpty ? "" : "，未匹配 \(unmatchedRows.count) 首没加")
            for failure in outcome.failures {
                text += "\n失败 \(failure.count) 首（如《\(failure.example)》）：\(failure.reason)"
            }
            if !outcome.note.isEmpty { text += "\n\(outcome.note)" }
            result = text
            let retrySongs = rows.filter { !$0.skipped }
                .filter { $0.matched == nil || !$0.addFailedReason.isEmpty }
                .map { row in
                    ImportRecord.RetrySong(
                        source: row.source, matched: row.matched,
                        score: row.score,
                        reason: row.matched == nil
                            ? row.unmatchedReason : row.addFailedReason)
                }
            records.insert(ImportRecord(
                playlistName: playlistName, platformName: platformName,
                total: rows.count, added: outcome.added,
                failed: outcome.failed, unmatched: unmatchedRows.count,
                retrySongs: retrySongs), at: 0)
            records = Array(records.prefix(50))
            saveRecords()
        } catch {
            // Keep the real reason (human words plus the
            // diagnostic tail) instead of a bare "稍后再试":
            // a screenshot of this line is the diagnosis.
            self.error = (error as? LocalizedError)?.errorDescription
                ?? "建歌单没成功：\(error.localizedDescription)"
            stage = ""
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ImportModel()
    @StateObject private var store = LibraryStore()
    @StateObject private var player = PlayerEngine()
    @State private var tab = 0
    @State private var showPlayer = false
    @AppStorage("appearance") private var appearance = "跟随系统"
    @AppStorage("bgEffect") private var bgEffect = true
    @AppStorage("bgStyle") private var bgStyle = "色彩渐变"
    @AppStorage("bgIntensity") private var bgIntensity = 0.6
    @AppStorage("bgRange") private var bgRange = 0.6
    @AppStorage("bgTheme") private var bgTheme = ThemeChoice.ember.rawValue
    @AppStorage("bgCustomVersion") private var bgCustomVersion = 0
    @AppStorage("miniNextButton") private var miniNextButton = true

    var body: some View {
        ZStack(alignment: .bottom) {
            backgroundLayer
            Group {
                switch tab {
                case 0: LibraryTab(store: store, player: player)
                case 1: TreasureTab(store: store, player: player, model: model)
                case 2: MemoriesTab(store: store, player: player)
                default: SettingsTab(model: model, store: store, player: player)
                }
            }
            VStack(spacing: 8) {
                miniBar
                bottomBar
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .tint(.pink)
        .preferredColorScheme(appearance == "浅色" ? .light
                              : appearance == "深色" ? .dark : nil)
        .sheet(isPresented: $showPlayer) {
            PlayerPage(player: player, store: store)
        }
        .task {
            player.store = store
            await model.appleMusic.refreshStatus()
            await store.load()
        }
    }

    private var backgroundLayer: some View {
        ZStack {
            Color(.systemBackground)
            if bgEffect, bgStyle == "自定义背景", bgCustomVersion > 0,
               let image = UIImage(contentsOfFile:
                    BackgroundThemePage.customURL.path) {
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .opacity(0.25 + 0.75 * bgIntensity)
                    .scaleEffect(0.9 + 0.3 * bgRange)
                    .blur(radius: 18 * (1 - bgIntensity))
                    .ignoresSafeArea()
                Color(.systemBackground).opacity(0.45)
                    .ignoresSafeArea()
            } else if bgEffect {
                let colors = (ThemeChoice(rawValue: bgTheme) ?? .ember).colors
                let radius = 260 + 520 * bgRange
                RadialGradient(colors: [colors[0].opacity(0.35 * bgIntensity), .clear],
                               center: .topLeading, startRadius: 0,
                               endRadius: radius)
                RadialGradient(colors: [colors[1].opacity(0.30 * bgIntensity), .clear],
                               center: .bottomTrailing, startRadius: 0,
                               endRadius: radius)
            }
        }
        .ignoresSafeArea()
    }

    private var miniBar: some View {
        Button { if player.current != nil { showPlayer = true } } label: {
            HStack(spacing: 10) {
                if let song = player.current {
                    SongCover(song: song, store: store, size: 38)
                    Text(song.title).font(.subheadline.bold())
                        .foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.headline).foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    if miniNextButton {
                        Button { player.next() } label: {
                            Image(systemName: "forward.fill")
                                .font(.headline).foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Spacer()
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 54)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack {
            tabButton(0, "资料库", "music.note.house.fill")
            tabButton(1, "宝藏库", "square.grid.2x2.fill")
            tabButton(2, "音乐回忆", "chart.bar.fill")
            tabButton(3, "设置", "gearshape.fill")
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
    }

    private func tabButton(_ index: Int, _ title: String, _ symbol: String) -> some View {
        Button { tab = index } label: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tab == index ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(tab == index ? Color.primary.opacity(0.14) : .clear,
                            in: Capsule())
                .accessibilityLabel(title)
        }
        .buttonStyle(.plain)
    }
}

/// 歌单迁移页: the original importer, reached from 宝藏库.
struct MigrationPage: View {
    @ObservedObject var model: ImportModel
    @State private var picking: MatchRow?
    @State private var scanning = false
    @State private var selectedPlatform = "网易云"
    @FocusState private var inputFocused: Bool

    private let platforms: [(name: String, symbol: String, color: Color, asset: String?)] = [
        ("Spotify", "waveform.circle.fill", .green, "PlatformSpotify"),
        ("网易云", "cloud.fill", .red, "PlatformNetease"),
        ("QQ音乐", "music.note.circle.fill", Color(red: 0.1, green: 0.75, blue: 0.35), "PlatformQQ"),
        ("酷狗", "headphones.circle.fill", .blue, "PlatformKugou"),
        ("酷我", "play.circle.fill", .orange, "PlatformKuwo"),
        ("波点", "dot.radiowaves.left.and.right", .purple, "PlatformBodian"),
        ("汽水", "bubbles.and.sparkles.fill", .teal, "PlatformQishui"),
        ("文本", "text.alignleft", .gray, nil),
    ]

    var body: some View {
        importTab
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [.pink, .orange],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("歌单搬家").font(.title3.bold())
                    Text("把收藏带到 Apple Music · 全免费").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 4) {
                ForEach(["选平台", "粘贴或扫码", "核对评分", "建歌单"], id: \.self) { step in
                    Text(step).font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.pink.opacity(0.12), in: Capsule())
                        .foregroundStyle(.pink)
                    if step != "建歌单" {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var importTab: some View {
            List {
                Section { header }
                    .listRowBackground(Color.clear)
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)], spacing: 10) {
                        ForEach(platforms, id: \.name) { platform in
                            Button { selectedPlatform = platform.name } label: {
                                VStack(spacing: 6) {
                                    if let asset = platform.asset, UIImage(named: asset) != nil {
                                        Image(asset)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 42, height: 42)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    } else {
                                        Image(systemName: platform.symbol)
                                            .font(.title2)
                                            .foregroundStyle(platform.color)
                                            .frame(width: 42, height: 42)
                                    }
                                    Text(platform.name).font(.caption.bold())
                                        .foregroundStyle(.primary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(selectedPlatform == platform.name
                                            ? platform.color.opacity(0.16)
                                            : Color.secondary.opacity(0.07),
                                            in: RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16)
                                    .stroke(selectedPlatform == platform.name ? platform.color : .clear,
                                            lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("从\(selectedPlatform)复制歌单分享链接粘贴到下面，或扫分享二维码。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Apple Music") {
                    HStack(spacing: 8) {
                        Image(systemName: model.appleMusic.canCreate
                              ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.appleMusic.canCreate ? .green : .orange)
                        Text(model.appleMusic.statusText).font(.subheadline.bold())
                    }
                    if !model.appleMusic.authorized {
                        Button("授权 Apple Music") {
                            Task { await model.appleMusic.requestAuthorization() }
                        }
                    }
                    if !model.appleMusic.searchNote.isEmpty {
                        Text(model.appleMusic.searchNote).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("歌单链接") {
                    TextEditor(text: $model.input)
                        .frame(minHeight: 76)
                        .focused($inputFocused)
                        .overlay(alignment: .topLeading) {
                            if model.input.isEmpty {
                                Text("粘贴歌单链接或分享口令…")
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8).padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }
                    HStack(spacing: 10) {
                        Button {
                            inputFocused = false
                            model.startRun()
                        } label: {
                            Label(model.busy ? "处理中…" : "读取并匹配", systemImage: "wand.and.stars")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button { scanning = true } label: {
                            Label("扫码", systemImage: "qrcode.viewfinder")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.busy)
                    }
                    if !model.rows.isEmpty, model.appleMusic.authorized, !model.unmatchedRows.isEmpty {
                        Button("开始匹配") { inputFocused = false; model.startMatching() }
                            .disabled(model.busy)
                    }
                    if model.isMatching {
                        Button(role: .destructive) { model.cancelMatching() } label: {
                            Label(model.stopping ? "正在停止…" : (model.rows.isEmpty ? "停止读取" : "停止匹配"),
                                  systemImage: "stop.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.stopping)
                    }
                    Text("支持 Spotify、网易云、QQ、酷狗、酷我、波点、汽水；咪咕要登录读不到。也可粘贴文本，每行「歌名 - 歌手」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.busy, model.progressTotal > 0 {
                    Section {
                        ProgressView(value: Double(model.progressDone),
                                     total: Double(max(model.progressTotal, 1)))
                            .tint(.pink)
                        Text(model.stage).font(.caption).foregroundStyle(.secondary)
                        if model.isMatching {
                            Button(role: .destructive) { model.cancelMatching() } label: {
                                Label(model.stopping ? "正在停止…" : "停止匹配",
                                      systemImage: "stop.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.stopping)
                        }
                    }
                } else if !model.stage.isEmpty || !model.error.isEmpty || !model.result.isEmpty {
                    Section {
                        if !model.stage.isEmpty { Text(model.stage) }
                        if !model.result.isEmpty { Text(model.result).foregroundStyle(.green) }
                        if !model.error.isEmpty { Text(model.error).foregroundStyle(.red) }
                    }
                }
                if !model.rows.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(model.playlistName).font(.headline)
                            Text("来源 \(model.platformName) · 共 \(model.rows.count) 首")
                                .font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                statCard("已匹配", model.matchedRows.count, .green)
                                statCard("未匹配", model.unmatchedRows.count - model.failedRows.count, .orange)
                                statCard("搜索失败", model.failedRows.count, .red)
                                statCard("已跳过", model.skippedRows.count, .gray)
                            }
                        }
                        ForEach(model.reasonCounts, id: \.reason) { entry in
                            LabeledContent(entry.reason, value: "\(entry.count) 首")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button {
                            inputFocused = false
                            model.startCreate()
                        } label: {
                            Label("在 Apple Music 建同名歌单（\(model.matchedRows.count) 首）",
                                  systemImage: "music.note.list")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy || model.matchedRows.isEmpty || !model.appleMusic.canCreate)
                        if !model.appleMusic.canCreate {
                            Text("当前账号建不了歌单（没订阅或没授权）。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !model.unmatchedRows.isEmpty {
                    Section("未匹配（点一行手动选）") {
                        ForEach(model.unmatchedRows) { row in
                            rowView(row)
                                .contentShape(Rectangle())
                                .onTapGesture { picking = row }
                                .swipeActions { Button("跳过") { setSkipped(row, true) } }
                        }
                    }
                }
                if !model.matchedRows.isEmpty {
                    Section("已匹配") {
                        ForEach(model.matchedRows) { row in
                            rowView(row)
                                .contentShape(Rectangle())
                                .onTapGesture { picking = row }
                                .swipeActions { Button("跳过") { setSkipped(row, true) } }
                        }
                    }
                }
                if !model.skippedRows.isEmpty {
                    Section("已跳过") {
                        ForEach(model.skippedRows) { row in
                            rowView(row)
                                .swipeActions { Button("恢复") { setSkipped(row, false) } }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(TapGesture().onEnded { inputFocused = false })
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { inputFocused = false }
                }
            }
            .navigationTitle("歌单迁移")
            .task { await model.appleMusic.refreshStatus() }
            .sheet(item: $picking) { row in ManualPickView(model: model, row: row) }
            .sheet(isPresented: $scanning) {
                QRScannerView { code in
                    scanning = false
                    model.input = code
                    model.startRun()
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }

    func statCard(_ title: String, _ value: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.headline.bold()).foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private func setSkipped(_ row: MatchRow, _ skipped: Bool) {
        guard let index = model.rows.firstIndex(where: { $0.id == row.id }) else { return }
        model.rows[index].skipped = skipped
    }

    @ViewBuilder
    private func rowView(_ row: MatchRow) -> some View {
        HStack(spacing: 10) {
            coverView(row)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(row.source.title).font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    if row.matched != nil {
                        Text("\(row.score) 分")
                            .font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background((row.score >= 90 ? Color.green : row.score >= 70 ? Color.orange : Color.red).opacity(0.15), in: Capsule())
                            .foregroundStyle(row.score >= 90 ? .green : row.score >= 70 ? .orange : .red)
                    }
                }
                Text("\(row.source.artist)\(row.source.album.isEmpty ? "" : " · \(row.source.album)")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let matched = row.matched {
                    Text("→ \(matched.title) · \(matched.artist) · \(matched.album)\(matched.storefronts.isEmpty ? "" : "（\(matched.storefronts.joined(separator: "/"))区）")\(row.manual ? "（手动）" : row.tier > 1 ? "（次级匹配）" : "")")
                        .font(.caption).foregroundStyle(.green).lineLimit(2)
                }
                if !row.addFailedReason.isEmpty {
                    Text("加入失败：\(row.addFailedReason)").font(.caption).foregroundStyle(.red)
                } else if row.searchFailed {
                    Text("搜索失败，不是曲库没有").font(.caption).foregroundStyle(.red)
                } else if !row.unmatchedReason.isEmpty {
                    Text(row.unmatchedReason).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func coverView(_ row: MatchRow) -> some View {
        let url = row.matched?.cover ?? row.source.cover.flatMap(URL.init(string:))
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Color.pink.opacity(0.12)
                    Image(systemName: "music.note").foregroundStyle(.pink)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

func statCard(_ title: String, _ value: Int, _ color: Color) -> some View {
    VStack(spacing: 2) {
        Text("\(value)").font(.headline.bold()).foregroundStyle(color)
        Text(title).font(.caption2).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
    .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
}

struct RecordsPage: View {
    @ObservedObject var model: ImportModel

    var body: some View {
            List {
                if model.records.isEmpty {
                    ContentUnavailableView("还没有导入记录", systemImage: "clock.arrow.circlepath",
                                           description: Text("导入一次后保存在这里，没成功的歌可以重试。"))
                }
                ForEach(model.records) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.playlistName).font(.headline)
                        Text("\(record.platformName) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            statCard("成功", record.added, .green)
                            statCard("失败", record.failed, .red)
                            statCard("未匹配", record.unmatched, .orange)
                            statCard("共", record.total, .gray)
                        }
                        if !record.retrySongs.isEmpty {
                            NavigationLink {
                                MigrationPage(model: model)
                                    .onAppear { model.retry(record) }
                            } label: {
                                Text("重试未成功的 \(record.retrySongs.count) 首")
                            }
                            .disabled(model.busy)
                        }
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) { model.deleteRecord(record) }
                    }
                }
            }
            .navigationTitle("导入记录")
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 130) }
    }
}

struct ManualPickView: View {
    @ObservedObject var model: ImportModel
    var row: MatchRow
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var results: [CatalogSong] = []
    @State private var searching = false
    @State private var error = ""
    @FocusState private var termFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section("原歌曲") {
                    Text(row.source.title)
                    Text("\(row.source.artist)\(row.source.album.isEmpty ? "" : " · \(row.source.album)")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Apple Music 搜索（账号区优先）") {
                    HStack {
                        TextField("歌名 歌手", text: $term)
                            .textInputAutocapitalization(.never)
                            .focused($termFocused)
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        Button(searching ? "搜…" : "搜索") {
                            termFocused = false
                            Task { await search() }
                        }
                        .disabled(searching || term.isEmpty)
                    }
                    if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
                    ForEach(results) { candidate in
                        Button { pick(candidate) } label: {
                            HStack(spacing: 10) {
                                AsyncImage(url: candidate.cover) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        ZStack {
                                            Color.pink.opacity(0.12)
                                            Image(systemName: "music.note").foregroundStyle(.pink)
                                        }
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.title).foregroundStyle(.primary)
                                    Text("\(candidate.artist) · \(candidate.album)\(candidate.storefronts.isEmpty ? "" : "（\(candidate.storefronts.joined(separator: "/"))区）")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("跳过这首", role: .destructive) {
                        if let index = model.rows.firstIndex(where: { $0.id == row.id }) {
                            model.rows[index].skipped = true
                        }
                        dismiss()
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { termFocused = false }
                }
            }
            .navigationTitle("手动选歌")
            .task {
                term = "\(row.source.title) \(row.source.artist)"
                await search()
            }
        }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        do {
            results = try await model.appleMusic.search(term)
            error = results.isEmpty ? "没搜到" : ""
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func pick(_ candidate: CatalogSong) {
        if let index = model.rows.firstIndex(where: { $0.id == row.id }) {
            model.rows[index].matched = candidate
            model.rows[index].tier = 0
            model.rows[index].score = Matcher.score(source: row.source, candidate: candidate)
            model.rows[index].searchFailed = false
            model.rows[index].unmatchedReason = ""
            model.rows[index].manual = true
            model.rows[index].skipped = false
        }
        dismiss()
    }
}
