import SwiftUI

struct MatchRow: Identifiable {
    var id: UUID { source.id }
    var source: SourceSong
    var matched: CatalogSong?
    var tier = 0
    var searchFailed = false
    var unmatchedReason = ""
    var skipped = false
    var manual = false
    var addFailedReason = ""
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

    let appleMusic = AppleMusicService()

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
        var done = 0
        var failures = 0
        var firstError = ""
        var stopped = ""
        var iterator = pendingItems.makeIterator()
        await withTaskGroup(of: (Int, MatchOutcome).self) { @MainActor group in
            func enqueue() {
                guard let (index, source) = iterator.next() else { return }
                group.addTask { (index, await service.match(source)) }
            }
            for _ in 0..<min(3, pending.count) { enqueue() }
            while let (index, outcome) = await group.next() {
                done += 1
                switch outcome {
                case .matched(let song, let tier):
                    rows[index].matched = song
                    rows[index].tier = tier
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
        } catch {
            self.error = "建歌单失败：\(AppleMusicService.describe(error))"
            stage = ""
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ImportModel()
    @State private var picking: MatchRow?

    var body: some View {
        NavigationStack {
            List {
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
                    Text("支持网易云、QQ、酷狗、酷我、波点、汽水歌单链接或分享口令；咪咕公开接口要登录，读不到。也可粘贴文本，每行「歌名 - 歌手」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(model.busy ? "处理中…" : "读取并匹配") {
                        Task { await model.run() }
                    }
                    .disabled(model.busy || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        }
    }

    private func setSkipped(_ row: MatchRow, _ skipped: Bool) {
        guard let index = model.rows.firstIndex(where: { $0.id == row.id }) else { return }
        model.rows[index].skipped = skipped
    }

    @ViewBuilder
    private func rowView(_ row: MatchRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.source.title)
            Text("\(row.source.artist)\(row.source.album.isEmpty ? "" : " · \(row.source.album)")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let matched = row.matched {
                Text("→ \(matched.title) · \(matched.artist) · \(matched.album)\(matched.storefronts.isEmpty ? "" : "（\(matched.storefronts.joined(separator: "/"))区）")\(row.manual ? "（手动）" : row.tier > 1 ? "（次级匹配）" : "")")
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
            model.rows[index].searchFailed = false
            model.rows[index].unmatchedReason = ""
            model.rows[index].manual = true
            model.rows[index].skipped = false
        }
        dismiss()
    }
}
