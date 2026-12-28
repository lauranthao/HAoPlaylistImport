import SwiftUI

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
    @Published var stage = ""
    @Published var error = ""
    @Published var playlistName = ""
    @Published var platformName = ""
    @Published var rows: [MatchRow] = []
    @Published var result = ""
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

    var matchedRows: [MatchRow] { rows.filter { $0.matched != nil && !$0.skipped } }
    var unmatchedRows: [MatchRow] { rows.filter { $0.matched == nil && !$0.skipped } }
    var failedRows: [MatchRow] { rows.filter { $0.searchFailed && $0.matched == nil && !$0.skipped } }

    func cancelMatching() { cancelRequested = true }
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
        defer { busy = false }
        do {
            stage = "读取歌单…"
            let playlist = try await PlaylistParser.parse(input)
            playlistName = playlist.name
            platformName = playlist.platform.rawValue
            rows = playlist.songs.map { MatchRow(source: $0) }
            if playlist.dropped > 0 {
                stage = "歌单读到 \(playlist.songs.count) 首，\(playlist.dropped) 首读不到"
            }
            guard appleMusic.authorized else {
                stage = "歌单读到了，先授权 Apple Music 再匹配"
                return
            }
            await matchAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            stage = ""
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
        defer { busy = false }
        cancelRequested = false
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
                }
                stage = "匹配中 \(done)/\(pending.count)，已对上 \(matchedRows.count) 首"
                if cancelRequested {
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
                Task { @MainActor in self.stage = "加入 Apple Music \(done)/\(total)" }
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
            self.error = "建歌单失败：\(AppleMusicService.describe(error))"
            stage = ""
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ImportModel()
    @State private var picking: MatchRow?
    @State private var scanning = false
    @State private var selectedPlatform = "Spotify"

    var body: some View {
        TabView {
            importTab
                .tabItem { Label("导入", systemImage: "square.and.arrow.down") }
            recordsTab
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }
            settingsTab
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }

    private var importTab: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 6) {
                        ForEach(["选平台", "粘贴或扫码", "核对评分", "建歌单"], id: \.self) { step in
                            Text(step)
                                .font(.caption2)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                            if step != "建歌单" {
                                Image(systemName: "chevron.right")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)],
                              spacing: 10) {
                        ForEach(["Spotify", "网易云", "QQ音乐", "酷狗", "酷我", "波点", "汽水", "文本"],
                                id: \.self) { name in
                            Button {
                                selectedPlatform = name
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: name == "文本" ? "text.alignleft" : "music.note")
                                        .font(.title3)
                                    Text(name).font(.caption)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    selectedPlatform == name
                                        ? Color.accentColor.opacity(0.18)
                                        : Color.secondary.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("从\(selectedPlatform)复制歌单分享链接粘贴到下面，或扫分享二维码。全部功能免费，无会员、无内购。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Apple Music") {
                    Text(model.appleMusic.statusText)
                        .font(.subheadline)
                    if !model.appleMusic.authorized {
                        Button("授权 Apple Music") {
                            Task { await model.appleMusic.requestAuthorization() }
                        }
                    }
                    Text("建歌单要订阅；自签安装可能缺 MusicKit 权限，授权或建歌单会失败。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !model.appleMusic.searchNote.isEmpty {
                        Text(model.appleMusic.searchNote)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Section("歌单链接") {
                    TextEditor(text: $model.input)
                        .frame(minHeight: 72)
                    Text("支持 Spotify、网易云、QQ、酷狗、酷我、波点、汽水歌单链接或分享口令；咪咕公开接口要登录，读不到。也可粘贴文本，每行「歌名 - 歌手」，或扫码导入歌单二维码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(model.busy ? "处理中…" : "读取并匹配") {
                        Task { await model.run() }
                    }
                    .disabled(model.busy || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("扫码导入") { scanning = true }
                        .disabled(model.busy)
                    if !model.rows.isEmpty, model.appleMusic.authorized,
                       !model.unmatchedRows.isEmpty {
                        Button("开始匹配") { Task { await model.matchAll() } }
                            .disabled(model.busy)
                    }
                    if model.busy, !model.rows.isEmpty {
                        Button("停止匹配", role: .destructive) { model.cancelMatching() }
                    }
                }
                if !model.stage.isEmpty || !model.error.isEmpty || !model.result.isEmpty {
                    Section {
                        if !model.stage.isEmpty { Text(model.stage) }
                        if !model.result.isEmpty {
                            Text(model.result).foregroundStyle(.green)
                        }
                        if !model.error.isEmpty {
                            Text(model.error).foregroundStyle(.red)
                        }
                    }
                }
                if !model.rows.isEmpty {
                    Section {
                        LabeledContent("歌单", value: model.playlistName)
                        LabeledContent("来源", value: model.platformName)
                        LabeledContent("已匹配", value: "\(model.matchedRows.count) 首")
                        LabeledContent("未匹配", value: "\(model.unmatchedRows.count - model.failedRows.count) 首")
                        if !model.failedRows.isEmpty {
                            LabeledContent("搜索失败", value: "\(model.failedRows.count) 首")
                        }
                        if !model.skippedRows.isEmpty {
                            LabeledContent("已跳过", value: "\(model.skippedRows.count) 首")
                        }
                        ForEach(model.reasonCounts, id: \.reason) { entry in
                            LabeledContent(entry.reason, value: "\(entry.count) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("在 Apple Music 建同名歌单（\(model.matchedRows.count) 首）") {
                            Task { await model.create() }
                        }
                        .disabled(model.busy || model.matchedRows.isEmpty || !model.appleMusic.canCreate)
                        if !model.appleMusic.canCreate {
                            Text("当前账号建不了歌单（没订阅或没授权）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !model.unmatchedRows.isEmpty {
                    Section("未匹配（点一行手动选）") {
                        ForEach(model.unmatchedRows) { row in
                            rowView(row)
                                .contentShape(Rectangle())
                                .onTapGesture { picking = row }
                                .swipeActions {
                                    Button("跳过") { setSkipped(row, true) }
                                }
                        }
                    }
                }
                if !model.matchedRows.isEmpty {
                    Section("已匹配") {
                        ForEach(model.matchedRows) { row in
                            rowView(row)
                                .contentShape(Rectangle())
                                .onTapGesture { picking = row }
                                .swipeActions {
                                    Button("跳过") { setSkipped(row, true) }
                                }
                        }
                    }
                }
                if !model.skippedRows.isEmpty {
                    Section("已跳过") {
                        ForEach(model.skippedRows) { row in
                            rowView(row)
                                .swipeActions {
                                    Button("恢复") { setSkipped(row, false) }
                                }
                        }
                    }
                }
            }
            .navigationTitle("HAo 歌单导入")
            .task { await model.appleMusic.refreshStatus() }
            .sheet(item: $picking) { row in
                ManualPickView(model: model, row: row)
            }
            .sheet(isPresented: $scanning) {
                QRScannerView { code in
                    scanning = false
                    model.input = code
                    Task { await model.run() }
                }
            }
        }
    }


    private var recordsTab: some View {
        NavigationStack {
            List {
                if model.records.isEmpty {
                    Text("还没有导入记录。导入一次后会保存在这里，没成功的歌可以重试。")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.records) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.playlistName).font(.headline)
                        Text("\(record.platformName) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Text("成功 \(record.added)").foregroundStyle(.green)
                            Text("失败 \(record.failed)").foregroundStyle(.red)
                            Text("未匹配 \(record.unmatched)").foregroundStyle(.orange)
                            Text("共 \(record.total) 首").foregroundStyle(.secondary)
                        }.font(.caption)
                        if !record.retrySongs.isEmpty {
                            Button("重试未成功的 \(record.retrySongs.count) 首") {
                                model.retry(record)
                            }.disabled(model.busy)
                        }
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) { model.deleteRecord(record) }
                    }
                }
            }
            .navigationTitle("导入记录")
        }
    }

    private var settingsTab: some View {
        NavigationStack {
            List {
                Section("Apple Music") {
                    Text(model.appleMusic.statusText).font(.subheadline)
                    if !model.appleMusic.authorized {
                        Button("授权 Apple Music") {
                            Task { await model.appleMusic.requestAuthorization() }
                        }
                    }
                }
                Section("匹配") {
                    Stepper("最低匹配分：\(model.minScore)", value: $model.minScore,
                            in: 0...100, step: 5)
                        .onChange(of: model.minScore) { model.applyMinScore() }
                    Text("90 分以上基本是同一版；70-89 多半对但专辑或时长有出入；60-69 证据偏弱；低于 60 不建议自动导入。手动选的不受最低分影响。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("关于") {
                    LabeledContent("版本", value: "0.1.0 build 4")
                    Text("全部功能免费，无会员、无内购、无付费墙。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
        }
    }

    private func setSkipped(_ row: MatchRow, _ skipped: Bool) {
        guard let index = model.rows.firstIndex(where: { $0.id == row.id }) else { return }
        model.rows[index].skipped = skipped
    }

    @ViewBuilder
    private func rowView(_ row: MatchRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.source.title)
                Spacer()
                if row.matched != nil {
                    Text("\(row.score) 分")
                        .font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((row.score >= 90 ? Color.green : row.score >= 70 ? Color.orange : Color.red).opacity(0.15), in: Capsule())
                }
            }
            Text("\(row.source.artist)\(row.source.album.isEmpty ? "" : " · \(row.source.album)")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let matched = row.matched {
                Text("→ \(matched.title) · \(matched.artist) · \(matched.album)\(matched.storefronts.isEmpty ? "" : "（\(matched.storefronts.joined(separator: "/"))区）")\(row.manual ? "（手动）" : row.tier > 1 ? "（次级匹配）" : "") · 匹配分 \(row.score)")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if !row.addFailedReason.isEmpty {
                Text("加入失败：\(row.addFailedReason)")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if row.searchFailed {
                Text("搜索失败，不是曲库没有")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if !row.unmatchedReason.isEmpty {
                Text(row.unmatchedReason)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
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

    var body: some View {
        NavigationStack {
            List {
                Section("原歌曲") {
                    Text(row.source.title)
                    Text("\(row.source.artist)\(row.source.album.isEmpty ? "" : " · \(row.source.album)")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Apple Music 搜索") {
                    HStack {
                        TextField("歌名 歌手", text: $term)
                            .textInputAutocapitalization(.never)
                        Button(searching ? "搜…" : "搜索") { Task { await search() } }
                            .disabled(searching || term.isEmpty)
                    }
                    if !error.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    ForEach(results) { candidate in
                        Button {
                            pick(candidate)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.title).foregroundStyle(.primary)
                                Text("\(candidate.artist) · \(candidate.album)\(candidate.storefronts.isEmpty ? "" : "（\(candidate.storefronts.joined(separator: "/"))区）")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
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
            .navigationTitle("手动选歌")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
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
